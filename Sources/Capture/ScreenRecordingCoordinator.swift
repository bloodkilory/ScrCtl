import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit

@MainActor
public final class ScreenRecordingCoordinator: NSObject {
    private let overlayController: RecordingOverlayController
    private let videoQueue = DispatchQueue(label: "com.scrctl.record.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "com.scrctl.record.audio", qos: .userInitiated)

    private var stream: SCStream?
    private var streamOutput: RecordingStreamOutputProxy?
    private var encoder: VideoEncoder?
    private var durationTimer: Timer?
    private var windowTrackTimer: Timer?
    private var trackedWindowID: CGWindowID?
    private var prefetchedContentTask: Task<SCShareableContent, Error>?
    private var isStarting = false
    private var isStopping = false
    private var sessionGeneration: UInt64 = 0

    private weak var shortcutManager: ShortcutManager?
    private var onStateChanged: ((Bool, Int) -> Void)?
    private var onProcessingGIF: (() -> Void)?
    private var onComplete: ((RecordingCompletionResult) -> Void)?
    private var onDiscarded: (() -> Void)?
    private var onError: ((String) -> Void)?

    private var activeRequestedFormat: RecordingOutputFormat = .mp4
    private var activeQualityPreset: RecordingQualityPreset = .socialBalanced
    private var activeGifMaxDuration: Int = 30
    private var activeSourcePixelSize: CGSize = .zero
    private var activeSaveDirectory: URL = FileSaveService.defaultRecordingDirectory
    private var hasFallenBackToMP4 = false

    public var isSelecting: Bool { overlayController.isSelecting }
    public var isRecording: Bool { isStarting || stream != nil }

    public init(shortcutManager: ShortcutManager) {
        self.shortcutManager = shortcutManager
        self.overlayController = RecordingOverlayController(shortcutManager: shortcutManager)
        super.init()
    }

    public func beginSelection(
        mode: RecordingOverlayController.Mode,
        settings: AppSettings,
        onStateChanged: @escaping (Bool, Int) -> Void,
        onProcessingGIF: (() -> Void)? = nil,
        onComplete: @escaping (RecordingCompletionResult) -> Void,
        onDiscarded: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onError: @escaping (String) -> Void
    ) {
        guard !isRecording, !isSelecting else { return }

        guard CGPreflightScreenCaptureAccess() else {
            onError(L10n.tr("error.recording.permissionDenied"))
            return
        }

        let configuredGifMax = max(5, settings.gifMaxDurationSeconds)
        self.onStateChanged = onStateChanged
        self.onProcessingGIF = onProcessingGIF
        self.onComplete = onComplete
        self.onDiscarded = onDiscarded
        self.onError = onError

        overlayController.presentSelection(
            mode: mode,
            defaultQuality: settings.recordingQuality,
            defaultSystemAudio: settings.recordSystemAudio,
            defaultFormat: settings.recordingOutputFormat,
            gifMaxDurationSeconds: configuredGifMax,
            onStartRecording: { [weak self] target, quality, includeAudio, outputFormat in
                self?.startRecording(
                    target: target,
                    quality: quality,
                    includeAudio: includeAudio,
                    outputFormat: outputFormat,
                    gifMaxDurationSeconds: configuredGifMax,
                    saveDirectory: settings.recordingDirectoryURL
                )
            },
            onCancel: { [weak self] in
                self?.prefetchedContentTask?.cancel()
                self?.prefetchedContentTask = nil
                onCancel()
            }
        )

        prefetchedContentTask?.cancel()
        prefetchedContentTask = Task.detached(priority: .userInitiated) {
            try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
    }

    public func stopRecording() {
        guard !isStopping, let activeStream = stream else { return }
        isStopping = true

        let duration = overlayController.activeHUDModel.elapsedSeconds
        let currentEncoder = encoder
        let completeCB = onComplete
        let processingCB = onProcessingGIF
        let errorCB = onError

        let requestedFormat = activeRequestedFormat
        let fellBack = hasFallenBackToMP4
        let gifMaxDuration = activeGifMaxDuration
        let qualityPreset = activeQualityPreset
        let sourcePixelSize = activeSourcePixelSize
        let saveDir = activeSaveDirectory

        cleanupTimersAndHotkeys()
        stream = nil
        streamOutput = nil
        encoder = nil
        trackedWindowID = nil
        overlayController.dismissActiveHUD()
        onStateChanged?(false, 0)

        Task {
            try? await activeStream.stopCapture()
            do {
                guard let currentEncoder else {
                    throw VideoEncoderError.noFramesCaptured
                }
                let mp4URL = try await currentEncoder.finish()

                if requestedFormat == .gif && !fellBack {
                    let actualSeconds = (try? await AVURLAsset(url: mp4URL).load(.duration).seconds) ?? Double(duration)
                    if actualSeconds <= Double(gifMaxDuration) + 0.5 {
                        await MainActor.run {
                            processingCB?()
                        }
                        let gifSpec = RecordingCompressionConfig.computeGifSettings(
                            sourcePixelSize: sourcePixelSize,
                            preset: qualityPreset,
                            maxDurationSeconds: gifMaxDuration
                        )
                        if let gifURL = try? FileSaveService.uniqueRecordingURL(in: saveDir, ext: "gif"),
                           (try? await GifExportService.convertMP4ToGIF(sourceURL: mp4URL, outputURL: gifURL, spec: gifSpec)) != nil {
                            try? FileManager.default.removeItem(at: mp4URL)
                            let result = RecordingCompletionResult(
                                url: gifURL,
                                durationSeconds: duration,
                                requestedFormat: .gif,
                                actualFormat: .gif,
                                gifMaxDurationSeconds: gifMaxDuration
                            )
                            await MainActor.run {
                                self.isStopping = false
                                completeCB?(result)
                            }
                            return
                        }
                    }
                }

                let result = RecordingCompletionResult(
                    url: mp4URL,
                    durationSeconds: duration,
                    requestedFormat: requestedFormat,
                    actualFormat: .mp4,
                    gifMaxDurationSeconds: gifMaxDuration
                )
                await MainActor.run {
                    self.isStopping = false
                    completeCB?(result)
                }
            } catch {
                await MainActor.run {
                    self.isStopping = false
                    errorCB?(error.localizedDescription)
                }
            }
        }
    }

    public func discardRecording() {
        guard !isStopping else { return }
        let cb = onDiscarded
        cancelAll()
        cb?()
    }

    public func cancelAll() {
        sessionGeneration &+= 1
        isStarting = false
        prefetchedContentTask?.cancel()
        prefetchedContentTask = nil
        cleanupTimersAndHotkeys()
        overlayController.dismissAll()
        if let activeStream = stream {
            stream = nil
            Task {
                try? await activeStream.stopCapture()
            }
        }
        encoder?.cancel()
        encoder = nil
        streamOutput = nil
        trackedWindowID = nil
        isStopping = false
        onStateChanged?(false, 0)
    }

    private func startRecording(
        target: RecordingSelectionTarget,
        quality: RecordingQualityPreset,
        includeAudio: Bool,
        outputFormat: RecordingOutputFormat,
        gifMaxDurationSeconds: Int,
        saveDirectory: URL
    ) {
        sessionGeneration &+= 1
        let gen = sessionGeneration
        isStopping = false
        isStarting = true

        let outputURL: URL
        do {
            outputURL = try FileSaveService.uniqueRecordingURL(in: saveDirectory, ext: "mp4")
        } catch {
            cancelAll()
            onError?(L10n.tr("error.recording.startFailed", error.localizedDescription))
            return
        }

        let effectiveIncludeAudio = (outputFormat == .mp4) ? includeAudio : false
        let normalizedGifMax = max(5, gifMaxDurationSeconds)

        let displayID = CoordinateConverter.displayID(for: target.screen)
        let scale = target.screen.backingScaleFactor
        let displayCGFrame = CGDisplayBounds(displayID)
        let localRect: CGRect
        let sourcePixelSize: CGSize
        let hudLabel: String
        let targetWindowInfo: WindowInfo?

        switch target {
        case let .region(_, cgRect, _):
            localRect = CoordinateConverter.cgGlobalToDisplayLocal(cgRect, displayCGFrame: displayCGFrame)
            sourcePixelSize = CGSize(width: localRect.width * scale, height: localRect.height * scale)
            hudLabel = outputFormat == .gif
                ? L10n.tr("recording.hud.regionGif", quality.title)
                : L10n.tr("recording.hud.regionMp4", quality.title)
            targetWindowInfo = nil
            self.trackedWindowID = nil

        case let .window(info, _):
            localRect = CoordinateConverter.cgGlobalToDisplayLocal(info.cgFrame, displayCGFrame: displayCGFrame)
            sourcePixelSize = CGSize(width: info.cgFrame.width * scale, height: info.cgFrame.height * scale)
            if outputFormat == .gif {
                hudLabel = info.ownerName.isEmpty ? L10n.tr("recording.hud.windowGif") : L10n.tr("recording.hud.windowGifApp", info.ownerName)
            } else {
                hudLabel = info.ownerName.isEmpty ? L10n.tr("recording.hud.windowMp4") : L10n.tr("recording.hud.windowMp4App", info.ownerName)
            }
            targetWindowInfo = info
            self.trackedWindowID = info.windowID
        }

        self.activeRequestedFormat = outputFormat
        self.activeQualityPreset = quality
        self.activeGifMaxDuration = normalizedGifMax
        self.activeSourcePixelSize = sourcePixelSize
        self.activeSaveDirectory = saveDirectory
        self.hasFallenBackToMP4 = false

        let encodingSpec = RecordingCompressionConfig.computeVideoSettings(
            sourcePixelSize: sourcePixelSize,
            preset: quality
        )

        // Show recording border + HUD immediately so there is zero dead gap while encoder/stream initialize.
        overlayController.presentActiveHUD(
            aroundAppKitRect: target.appKitRect,
            onScreen: target.screen,
            label: hudLabel,
            isPreparing: true,
            requestedFormat: outputFormat,
            gifMaxDurationSeconds: normalizedGifMax,
            onStop: { [weak self] in
                self?.stopRecording()
            },
            onCancel: { [weak self] in
                self?.discardRecording()
            }
        )

        shortcutManager?.registerSessionKeys(
            onEscape: { [weak self] in self?.discardRecording() },
            onReturn: { [weak self] in self?.stopRecording() }
        )

        onStateChanged?(true, 0)

        let warmedTask = prefetchedContentTask
        prefetchedContentTask = nil

        Task {
            let encoderTask = Task.detached(priority: .userInitiated) {
                try VideoEncoder(
                    outputURL: outputURL,
                    spec: encodingSpec,
                    includesAudio: effectiveIncludeAudio
                )
            }

            do {
                var content: SCShareableContent
                if let warmedTask {
                    do {
                        content = try await warmedTask.value
                    } catch {
                        content = try await Task.detached(priority: .userInitiated) {
                            try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                        }.value
                    }
                } else {
                    content = try await Task.detached(priority: .userInitiated) {
                        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    }.value
                }

                if let info = targetWindowInfo,
                   !content.windows.contains(where: { $0.windowID == info.windowID }) {
                    content = try await Task.detached(priority: .userInitiated) {
                        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    }.value
                }

                let ownPID = ProcessInfo.processInfo.processIdentifier
                let excludedApps = content.applications.filter { $0.processID == ownPID }

                let filter: SCContentFilter
                let config = SCStreamConfiguration()

                if let info = targetWindowInfo {
                    if let scWindow = content.windows.first(where: { $0.windowID == info.windowID }) {
                        filter = SCContentFilter(desktopIndependentWindow: scWindow)
                        config.scalesToFit = true
                    } else {
                        guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                            throw NSError(domain: "ScrCtl.Record", code: 2, userInfo: [NSLocalizedDescriptionKey: L10n.tr("error.recording.windowClosed")])
                        }
                        filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])
                        config.sourceRect = localRect
                        self.trackedWindowID = nil
                    }
                } else {
                    guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                        throw NSError(domain: "ScrCtl.Record", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("error.recording.noDisplay")])
                    }
                    filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])
                    config.sourceRect = localRect
                }

                config.width = encodingSpec.width
                config.height = encodingSpec.height
                config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(encodingSpec.fps))
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.showsCursor = true
                config.queueDepth = 6
                config.capturesAudio = effectiveIncludeAudio
                config.excludesCurrentProcessAudio = true

                let videoEncoder = try await encoderTask.value

                guard self.sessionGeneration == gen && !self.isStopping else {
                    videoEncoder.cancel()
                    return
                }

                let proxy = RecordingStreamOutputProxy(encoder: videoEncoder) { [weak self] err in
                    Task { @MainActor in
                        self?.onError?(L10n.tr("error.recording.streamError", err.localizedDescription))
                        self?.cancelAll()
                    }
                }

                let scStream = SCStream(filter: filter, configuration: config, delegate: proxy)
                try scStream.addStreamOutput(proxy, type: .screen, sampleHandlerQueue: videoQueue)
                if effectiveIncludeAudio {
                    try scStream.addStreamOutput(proxy, type: .audio, sampleHandlerQueue: audioQueue)
                }
                try await scStream.startCapture()

                guard self.sessionGeneration == gen && !self.isStopping else {
                    Task { try? await scStream.stopCapture() }
                    videoEncoder.cancel()
                    return
                }

                self.stream = scStream
                self.streamOutput = proxy
                self.encoder = videoEncoder
                self.isStarting = false
                self.overlayController.activeHUDModel.isPreparing = false
                self.startTimers()
            } catch {
                if let created = try? await encoderTask.value {
                    created.cancel()
                }
                guard self.sessionGeneration == gen else { return }
                self.cancelAll()
                self.onError?(L10n.tr("error.recording.startFailed", error.localizedDescription))
            }
        }
    }

    private func startTimers() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRecording else { return }
                self.overlayController.activeHUDModel.elapsedSeconds += 1
                let elapsed = self.overlayController.activeHUDModel.elapsedSeconds
                if self.activeRequestedFormat == .gif && !self.hasFallenBackToMP4 && elapsed > self.activeGifMaxDuration {
                    self.hasFallenBackToMP4 = true
                    self.overlayController.activeHUDModel.didFallBackToMP4 = true
                    self.overlayController.activeHUDModel.labelText = L10n.tr("recording.hud.gifFallback", self.activeGifMaxDuration)
                }
                self.onStateChanged?(true, elapsed)
            }
        }

        if let trackedID = trackedWindowID {
            let primaryHeight = CoordinateConverter.primaryDisplayHeight()
            windowTrackTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isRecording else { return }
                    let windows = WindowSnapshotService.captureOnScreenWindows(primaryDisplayHeight: primaryHeight)
                    if let updated = windows.first(where: { $0.windowID == trackedID }) {
                        self.overlayController.updateActiveBorderRect(updated.appKitFrame)
                    }
                }
            }
        }
    }

    private func cleanupTimersAndHotkeys() {
        durationTimer?.invalidate()
        durationTimer = nil
        windowTrackTimer?.invalidate()
        windowTrackTimer = nil
        shortcutManager?.unregisterSessionKeys()
    }
}

private final class RecordingStreamOutputProxy: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let encoder: VideoEncoder
    private let onStreamError: @Sendable (Error) -> Void

    init(encoder: VideoEncoder, onStreamError: @escaping @Sendable (Error) -> Void) {
        self.encoder = encoder
        self.onStreamError = onStreamError
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            encoder.appendVideoSampleBuffer(sampleBuffer)
        case .audio:
            encoder.appendAudioSampleBuffer(sampleBuffer)
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onStreamError(error)
    }
}
