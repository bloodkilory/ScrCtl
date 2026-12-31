import AppKit
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit

@MainActor
public final class ScrollCaptureCoordinator: NSObject {
    private let previewController = ScrollPreviewPanelController()
    private let sampleQueue = DispatchQueue(label: "com.scrctl.scroll.samples", qos: .userInteractive)

    private var stream: SCStream?
    private var streamOutput: StreamOutputProxy?
    private var worker: ScrollStitchWorker?
    private var isFinishing = false

    private var onComplete: ((CGImage) -> Void)?
    private var onCancel: (() -> Void)?
    private var onError: ((String) -> Void)?
    private weak var shortcutManager: ShortcutManager?

    public var isActive: Bool { stream != nil }

    public init(shortcutManager: ShortcutManager) {
        self.shortcutManager = shortcutManager
        super.init()
    }

    public func start(
        request: FreezeCaptureOverlayController.ScrollLaunchRequest,
        onComplete: @escaping (CGImage) -> Void,
        onCancel: @escaping () -> Void,
        onError: @escaping (String) -> Void
    ) {
        stopInternal()

        self.onComplete = onComplete
        self.onCancel = onCancel
        self.onError = onError
        self.isFinishing = false

        // Do NOT pre-seed ImageStitcher with request.initialImage (whose cropped bounds may differ by ±1px
        // from SCStream's frames). Keep it as fallback & initial sidebar preview until stream Frame 0 arrives.
        let stitchWorker = ScrollStitchWorker(fallbackInitialImage: request.initialImage)
        self.worker = stitchWorker

        previewController.present(
            aroundAppKitRect: request.appKitRect,
            onScreen: request.screen,
            initialImage: request.initialImage,
            onFinish: { [weak self] in
                self?.finishCapture()
            },
            onCancel: { [weak self] in
                self?.cancelCapture()
            }
        )

        shortcutManager?.registerSessionKeys(
            onEscape: { [weak self] in
                self?.finishCapture()
            },
            onReturn: nil
        )

        Task {
            do {
                try await startStream(for: request, worker: stitchWorker)
            } catch {
                await MainActor.run {
                    let msg = error.localizedDescription
                    self.stopInternal()
                    self.onError?(L10n.tr("error.scroll.startFailed", msg))
                }
            }
        }
    }

    public func finishCapture() {
        guard !isFinishing else { return }
        isFinishing = true

        let activeWorker = worker
        let completeCB = onComplete
        let cancelCB = onCancel
        let activeStream = stream
        stream = nil
        streamOutput = nil
        worker = nil
        shortcutManager?.unregisterSessionKeys()

        Task {
            if let activeStream {
                try? await activeStream.stopCapture()
            }
            let finalImage: CGImage? = await withCheckedContinuation { continuation in
                sampleQueue.async {
                    let img = activeWorker?.finalizeImage()
                    continuation.resume(returning: img)
                }
            }

            await MainActor.run {
                self.previewController.dismiss()
                self.isFinishing = false
                if let finalImage {
                    completeCB?(finalImage)
                } else {
                    cancelCB?()
                }
            }
        }
    }

    public func cancelCapture() {
        let cancelCB = onCancel
        stopInternal()
        cancelCB?()
    }

    private func stopInternal() {
        shortcutManager?.unregisterSessionKeys()
        previewController.dismiss()
        if let activeStream = stream {
            stream = nil
            Task {
                try? await activeStream.stopCapture()
            }
        }
        streamOutput = nil
        worker = nil
        isFinishing = false
    }

    private func startStream(
        for request: FreezeCaptureOverlayController.ScrollLaunchRequest,
        worker: ScrollStitchWorker
    ) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let displayID = CoordinateConverter.displayID(for: request.screen)
        guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
            throw NSError(domain: "ScrCtl.Scroll", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("error.scroll.noDisplay")])
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(
            display: scDisplay,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )

        let displayCGFrame = CGDisplayBounds(displayID)
        let rawLocal = CoordinateConverter.cgGlobalToDisplayLocal(request.cgRect, displayCGFrame: displayCGFrame)
        let snappedLocal = CGRect(
            x: floor(rawLocal.origin.x),
            y: floor(rawLocal.origin.y),
            width: max(16, floor(rawLocal.width)),
            height: max(24, floor(rawLocal.height))
        ).intersection(CGRect(origin: .zero, size: displayCGFrame.size))

        let scale = request.screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = snappedLocal
        config.width = max(16, Int((snappedLocal.width * scale).rounded()))
        config.height = max(24, Int((snappedLocal.height * scale).rounded()))
        config.scalesToFit = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 24)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.queueDepth = 4

        let proxy = StreamOutputProxy(
            onSample: { [weak self] sampleBuffer in
                self?.processSampleBuffer(sampleBuffer, worker: worker)
            },
            onStopError: { [weak self] error in
                Task { @MainActor in
                    guard let self, !self.isFinishing else { return }
                    self.stopInternal()
                    self.onError?(L10n.tr("error.scroll.streamInterrupted", error.localizedDescription))
                }
            }
        )
        let scStream = SCStream(filter: filter, configuration: config, delegate: proxy)
        try scStream.addStreamOutput(proxy, type: .screen, sampleHandlerQueue: sampleQueue)
        try await scStream.startCapture()

        self.stream = scStream
        self.streamOutput = proxy
    }

    private nonisolated func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, worker: ScrollStitchWorker) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        guard let frameImage = Self.makeCGImage(from: pixelBuffer) else { return }
        guard let update = worker.process(frame: frameImage) else { return }

        Task { @MainActor [weak self] in
            guard let self, !self.isFinishing else { return }
            switch update {
            case let .initialized(width, height):
                self.previewController.updatePreview(
                    image: nil,
                    width: width,
                    height: height,
                    frameCount: 1,
                    status: L10n.tr("scroll.status.ready")
                )
            case let .stitched(thumb, width, height, frameCount):
                self.previewController.updatePreview(
                    image: thumb,
                    width: width,
                    height: height,
                    frameCount: frameCount,
                    status: L10n.tr("scroll.status.stitched", frameCount)
                )
            case let .noOverlapMatch(width, height, frameCount):
                self.previewController.updatePreview(
                    image: nil,
                    width: width,
                    height: height,
                    frameCount: frameCount,
                    status: L10n.tr("scroll.status.noOverlap")
                )
            case let .heightLimitReached(width, height, frameCount):
                self.previewController.updatePreview(
                    image: nil,
                    width: width,
                    height: height,
                    frameCount: frameCount,
                    status: L10n.tr("scroll.status.heightLimit")
                )
                self.finishCapture()
            }
        }
    }

    private nonisolated static func makeCGImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }

        let colorSpace: CGColorSpace
        if let attached = CVImageBufferGetColorSpace(pixelBuffer)?.takeUnretainedValue() {
            colorSpace = attached
        } else {
            colorSpace = CGColorSpaceCreateDeviceRGB()
        }

        let srcBitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let provider = CGDataProvider(dataInfo: nil, data: baseAddress, size: bytesPerRow * height, releaseData: { _, _, _ in }),
              let tempImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: srcBitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            return nil
        }

        // Copy out into a standalone CGImage so pixelBuffer can be unlocked immediately
        guard let copyCtx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        copyCtx.draw(tempImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return copyCtx.makeImage()
    }
}

private enum ScrollWorkerUpdate: Sendable {
    case initialized(width: Int, height: Int)
    case stitched(thumbnail: CGImage?, width: Int, height: Int, frameCount: Int)
    case noOverlapMatch(width: Int, height: Int, frameCount: Int)
    case heightLimitReached(width: Int, height: Int, frameCount: Int)
}

/// Strictly confined to `ScrollCaptureCoordinator.sampleQueue` so stitching never blocks `@MainActor`.
private final class ScrollStitchWorker: @unchecked Sendable {
    private let stitcher = ImageStitcher()
    private let fallbackInitialImage: CGImage
    private var lastPreviewTimestamp: TimeInterval = 0
    private var hasSeededStream = false
    private var isFinalized = false

    init(fallbackInitialImage: CGImage) {
        self.fallbackInitialImage = fallbackInitialImage
    }

    func process(frame: CGImage) -> ScrollWorkerUpdate? {
        guard !isFinalized else { return nil }
        let outcome = stitcher.appendFrame(frame)
        switch outcome {
        case let .initialized(totalHeight):
            hasSeededStream = true
            return .initialized(width: frame.width, height: totalHeight)

        case let .stitched(_, totalHeight):
            let now = ProcessInfo.processInfo.systemUptime
            let shouldRefreshThumb = (now - lastPreviewTimestamp >= 0.18) || stitcher.frameCount <= 2
            var thumb: CGImage?
            if shouldRefreshThumb {
                lastPreviewTimestamp = now
                thumb = stitcher.buildPreviewThumbnail(maxWidth: 220)
            }
            return .stitched(thumbnail: thumb, width: frame.width, height: totalHeight, frameCount: stitcher.frameCount)

        case .noOverlapMatch:
            return .noOverlapMatch(width: frame.width, height: stitcher.totalHeight, frameCount: stitcher.frameCount)

        case .heightLimitReached:
            return .heightLimitReached(width: frame.width, height: stitcher.totalHeight, frameCount: stitcher.frameCount)

        case .skippedDuplicate:
            return nil
        }
    }

    func finalizeImage() -> CGImage? {
        isFinalized = true
        if hasSeededStream, let stitched = stitcher.buildFinalImage() {
            return stitched
        }
        return fallbackInitialImage
    }
}

private final class StreamOutputProxy: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let onSample: @Sendable (CMSampleBuffer) -> Void
    private let onStopError: @Sendable (Error) -> Void

    init(
        onSample: @escaping @Sendable (CMSampleBuffer) -> Void,
        onStopError: @escaping @Sendable (Error) -> Void
    ) {
        self.onSample = onSample
        self.onStopError = onStopError
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .screen {
            onSample(sampleBuffer)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onStopError(error)
    }
}
