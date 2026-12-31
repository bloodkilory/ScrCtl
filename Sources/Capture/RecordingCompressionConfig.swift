import CoreGraphics
import Foundation

public enum RecordingOutputFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case mp4
    case gif

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mp4: return "MP4"
        case .gif: return "GIF"
        }
    }

    public var fileExtension: String {
        switch self {
        case .mp4: return "mp4"
        case .gif: return "gif"
        }
    }

    public var detailLabel: String {
        switch self {
        case .mp4: return L10n.tr("recording.format.mp4.detail")
        case .gif: return L10n.tr("recording.format.gif.detail")
        }
    }
}

public enum RecordingQualityPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case socialBalanced
    case highDefinition

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .socialBalanced: return L10n.tr("recording.quality.social.title")
        case .highDefinition: return L10n.tr("recording.quality.hd.title")
        }
    }

    public var detailLabel: String {
        switch self {
        case .socialBalanced: return L10n.tr("recording.quality.social.detail")
        case .highDefinition: return L10n.tr("recording.quality.hd.detail")
        }
    }

    public var maxLongEdge: CGFloat {
        switch self {
        case .socialBalanced: return 1920
        case .highDefinition: return 2560
        }
    }

    public var gifMaxLongEdge: CGFloat {
        switch self {
        case .socialBalanced: return 960
        case .highDefinition: return 1120
        }
    }

    public var gifTargetFPS: Double {
        switch self {
        case .socialBalanced: return 12.0
        case .highDefinition: return 15.0
        }
    }

    public var targetFPS: Int { 30 }
}

public struct VideoEncodingSpec: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let bitRate: Int
    public let fps: Int
    public let keyFrameInterval: Int

    public init(width: Int, height: Int, bitRate: Int, fps: Int = 30, keyFrameInterval: Int = 60) {
        self.width = width
        self.height = height
        self.bitRate = bitRate
        self.fps = fps
        self.keyFrameInterval = keyFrameInterval
    }
}

public struct GifEncodingSpec: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let fps: Double
    public let maxDurationSeconds: Int
    public let staticFrameMADThreshold: Double
    public let maxMergedFrameDelay: Double

    public init(
        width: Int,
        height: Int,
        fps: Double,
        maxDurationSeconds: Int = 30,
        staticFrameMADThreshold: Double = 1.2,
        maxMergedFrameDelay: Double = 2.0
    ) {
        self.width = width
        self.height = height
        self.fps = fps
        self.maxDurationSeconds = maxDurationSeconds
        self.staticFrameMADThreshold = staticFrameMADThreshold
        self.maxMergedFrameDelay = maxMergedFrameDelay
    }
}

public struct RecordingCompletionResult: Sendable {
    public let url: URL
    public let durationSeconds: Int
    public let requestedFormat: RecordingOutputFormat
    public let actualFormat: RecordingOutputFormat
    public let gifMaxDurationSeconds: Int

    public var fellBackToMP4: Bool {
        requestedFormat == .gif && actualFormat == .mp4
    }

    public init(
        url: URL,
        durationSeconds: Int,
        requestedFormat: RecordingOutputFormat,
        actualFormat: RecordingOutputFormat,
        gifMaxDurationSeconds: Int
    ) {
        self.url = url
        self.durationSeconds = durationSeconds
        self.requestedFormat = requestedFormat
        self.actualFormat = actualFormat
        self.gifMaxDurationSeconds = gifMaxDurationSeconds
    }
}

public enum RecordingCompressionConfig {
    /// Computes H.264-compliant even dimensions and adaptive bitrate balanced for social sharing.
    public static func computeVideoSettings(
        sourcePixelSize: CGSize,
        preset: RecordingQualityPreset
    ) -> VideoEncodingSpec {
        let rawW = max(16.0, sourcePixelSize.width)
        let rawH = max(16.0, sourcePixelSize.height)
        let longEdge = max(rawW, rawH)
        let scale = longEdge > preset.maxLongEdge ? (preset.maxLongEdge / longEdge) : 1.0

        let scaledW = rawW * scale
        let scaledH = rawH * scale

        let evenW = max(16, (Int(scaledW.rounded()) / 2) * 2)
        let evenH = max(16, (Int(scaledH.rounded()) / 2) * 2)

        let pixelCount = Double(evenW * evenH)
        let fps = Double(preset.targetFPS)

        let bppFactor: Double
        let minBitrate: Int
        let maxBitrate: Int

        switch preset {
        case .socialBalanced:
            bppFactor = 0.085
            minBitrate = 1_200_000
            maxBitrate = 4_500_000
        case .highDefinition:
            bppFactor = 0.14
            minBitrate = 2_500_000
            maxBitrate = 8_000_000
        }

        let rawBitrate = Int(pixelCount * fps * bppFactor)
        let clampedBitrate = min(max(rawBitrate, minBitrate), maxBitrate)

        return VideoEncodingSpec(
            width: evenW,
            height: evenH,
            bitRate: clampedBitrate,
            fps: preset.targetFPS,
            keyFrameInterval: preset.targetFPS * 2
        )
    }

    /// Computes compact GIF dimensions (preserving aspect ratio without upscaling) and frame rate.
    public static func computeGifSettings(
        sourcePixelSize: CGSize,
        preset: RecordingQualityPreset,
        maxDurationSeconds: Int = 30
    ) -> GifEncodingSpec {
        let rawW = max(16.0, sourcePixelSize.width)
        let rawH = max(16.0, sourcePixelSize.height)
        let longEdge = max(rawW, rawH)
        let maxCap = preset.gifMaxLongEdge
        let scale = longEdge > maxCap ? (maxCap / longEdge) : 1.0

        let evenW = max(16, (Int((rawW * scale).rounded()) / 2) * 2)
        let evenH = max(16, (Int((rawH * scale).rounded()) / 2) * 2)

        return GifEncodingSpec(
            width: evenW,
            height: evenH,
            fps: preset.gifTargetFPS,
            maxDurationSeconds: max(5, maxDurationSeconds)
        )
    }
}
