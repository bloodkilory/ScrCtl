@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit

public enum VideoEncoderError: LocalizedError {
    case writerInitializationFailed(String)
    case noFramesCaptured
    case writingFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .writerInitializationFailed(msg): return L10n.tr("error.encoder.initFailed", msg)
        case .noFramesCaptured: return L10n.tr("error.encoder.noFrames")
        case let .writingFailed(msg): return L10n.tr("error.encoder.writingFailed", msg)
        }
    }
}

/// Thread-safe, serial-queue-isolated H.264 MP4 encoder backed by `AVAssetWriter`.
public final class VideoEncoder: @unchecked Sendable {
    public let outputURL: URL
    public let spec: VideoEncodingSpec
    public let includesAudio: Bool

    private let queue = DispatchQueue(label: "com.scrctl.video.encoder", qos: .userInitiated)
    private let assetWriter: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?

    private var hasStartedSession = false
    private var videoFrameCount = 0
    private var isStopped = false

    public init(outputURL: URL, spec: VideoEncodingSpec, includesAudio: Bool) throws {
        self.outputURL = outputURL
        self.spec = spec
        self.includesAudio = includesAudio

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw VideoEncoderError.writerInitializationFailed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true

        let compressionProps: [String: Any] = [
            AVVideoAverageBitRateKey: spec.bitRate,
            AVVideoMaxKeyFrameIntervalKey: spec.keyFrameInterval,
            AVVideoExpectedSourceFrameRateKey: spec.fps,
            AVVideoAllowFrameReorderingKey: true,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        ]

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: spec.width,
            AVVideoHeightKey: spec.height,
            AVVideoCompressionPropertiesKey: compressionProps,
        ]

        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true

        guard writer.canAdd(vInput) else {
            throw VideoEncoderError.writerInitializationFailed(L10n.tr("error.encoder.cannotAddTrack"))
        }
        writer.add(vInput)

        var aInput: AVAssetWriterInput?
        if includesAudio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ]
            let candidate = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            candidate.expectsMediaDataInRealTime = true
            if writer.canAdd(candidate) {
                writer.add(candidate)
                aInput = candidate
            }
        }

        guard writer.startWriting() else {
            throw VideoEncoderError.writerInitializationFailed(writer.error?.localizedDescription ?? L10n.tr("error.encoder.startFailed"))
        }

        self.assetWriter = writer
        self.videoInput = vInput
        self.audioInput = aInput
    }

    public func appendVideoSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete,
              CMSampleBufferGetImageBuffer(sampleBuffer) != nil else {
            return
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid else { return }

        queue.async { [self] in
            guard !isStopped, assetWriter.status == .writing else { return }
            if !hasStartedSession {
                assetWriter.startSession(atSourceTime: pts)
                hasStartedSession = true
            }
            if videoInput.isReadyForMoreMediaData {
                if videoInput.append(sampleBuffer) {
                    videoFrameCount += 1
                }
            }
        }
    }

    public func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard includesAudio, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        queue.async { [self] in
            guard !isStopped, hasStartedSession, assetWriter.status == .writing else { return }
            if let audioInput, audioInput.isReadyForMoreMediaData {
                audioInput.append(sampleBuffer)
            }
        }
    }

    public func finish() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !isStopped else {
                    continuation.resume(returning: outputURL)
                    return
                }
                isStopped = true

                guard hasStartedSession, videoFrameCount > 0 else {
                    assetWriter.cancelWriting()
                    try? FileManager.default.removeItem(at: outputURL)
                    continuation.resume(throwing: VideoEncoderError.noFramesCaptured)
                    return
                }

                videoInput.markAsFinished()
                audioInput?.markAsFinished()

                assetWriter.finishWriting {
                    if self.assetWriter.status == .completed {
                        continuation.resume(returning: self.outputURL)
                    } else {
                        let msg = self.assetWriter.error?.localizedDescription ?? L10n.tr("error.encoder.unknownWrite")
                        continuation.resume(throwing: VideoEncoderError.writingFailed(msg))
                    }
                }
            }
        }
    }

    public func cancel() {
        queue.async { [self] in
            guard !isStopped else { return }
            isStopped = true
            assetWriter.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
        }
    }
}
