@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum GifExportError: LocalizedError {
    case noVideoTrack
    case noFramesDecoded
    case destinationCreationFailed
    case finalizationFailed

    public var errorDescription: String? {
        switch self {
        case .noVideoTrack: return L10n.tr("error.gif.noVideoTrack")
        case .noFramesDecoded: return L10n.tr("error.gif.noFramesDecoded")
        case .destinationCreationFailed: return L10n.tr("error.gif.destinationCreationFailed")
        case .finalizationFailed: return L10n.tr("error.gif.finalizationFailed")
        }
    }
}

public struct GifExportStats: Equatable, Sendable {
    public let sampledFrames: Int
    public let writtenFrames: Int
    public let outputURL: URL

    public init(sampledFrames: Int, writtenFrames: Int, outputURL: URL) {
        self.sampledFrames = sampledFrames
        self.writtenFrames = writtenFrames
        self.outputURL = outputURL
    }
}

/// Streams a recorded MP4 into an optimized animated GIF via `AVAssetReader` + `ImageIO`,
/// merging near-identical consecutive frames into extended delays to shrink output size.
public enum GifExportService {
    public static func convertMP4ToGIF(
        sourceURL: URL,
        outputURL: URL,
        spec: GifEncodingSpec
    ) async throws -> GifExportStats {
        let asset = AVURLAsset(url: sourceURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else {
            throw GifExportError.noVideoTrack
        }

        return try await Task.detached(priority: .userInitiated) {
            if FileManager.default.fileExists(atPath: outputURL.path) {
                try? FileManager.default.removeItem(at: outputURL)
            }

            let reader = try AVAssetReader(asset: asset)
            let outputSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: spec.width,
                kCVPixelBufferHeightKey as String: spec.height,
            ]
            let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            trackOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(trackOutput) else {
                throw GifExportError.noFramesDecoded
            }
            reader.add(trackOutput)
            guard reader.startReading() else {
                throw GifExportError.noFramesDecoded
            }

            guard let dest = CGImageDestinationCreateWithURL(
                outputURL as CFURL,
                UTType.gif.identifier as CFString,
                0,
                nil
            ) else {
                reader.cancelReading()
                throw GifExportError.destinationCreationFailed
            }

            let fileProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFLoopCount: 0,
                ],
            ]
            CGImageDestinationSetProperties(dest, fileProperties as CFDictionary)

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let graySpace = CGColorSpaceCreateDeviceGray()
            let step = 1.0 / max(1.0, spec.fps)
            var nextSampleTime = 0.0
            var sampledFrames = 0
            var writtenFrames = 0

            var pendingImage: CGImage?
            var pendingDelay = step
            var pendingHash: [UInt8]?

            func flushPending() {
                guard let img = pendingImage else { return }
                let clampedDelay = max(0.02, pendingDelay)
                let frameProperties: [CFString: Any] = [
                    kCGImagePropertyGIFDictionary: [
                        kCGImagePropertyGIFDelayTime: clampedDelay,
                        kCGImagePropertyGIFUnclampedDelayTime: clampedDelay,
                        kCGImagePropertyGIFHasGlobalColorMap: false,
                    ],
                ]
                CGImageDestinationAddImage(dest, img, frameProperties as CFDictionary)
                writtenFrames += 1
                pendingImage = nil
            }

            while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
                let ptsSeconds = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                guard ptsSeconds.isFinite else { continue }
                if ptsSeconds + 0.001 < nextSampleTime {
                    continue
                }
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
                      let frameImage = makeCGImage(from: pixelBuffer, colorSpace: colorSpace) else {
                    continue
                }

                sampledFrames += 1
                nextSampleTime = ptsSeconds + step
                let currentHash = lumaFingerprint(from: frameImage, graySpace: graySpace)

                if let prevHash = pendingHash,
                   pendingImage != nil,
                   meanAbsoluteDiff(prevHash, currentHash) < spec.staticFrameMADThreshold,
                   pendingDelay + step <= spec.maxMergedFrameDelay {
                    pendingDelay += step
                } else {
                    flushPending()
                    pendingImage = frameImage
                    pendingDelay = step
                    pendingHash = currentHash
                }
            }

            flushPending()

            guard sampledFrames > 0, writtenFrames > 0 else {
                try? FileManager.default.removeItem(at: outputURL)
                throw GifExportError.noFramesDecoded
            }

            guard CGImageDestinationFinalize(dest) else {
                try? FileManager.default.removeItem(at: outputURL)
                throw GifExportError.finalizationFailed
            }

            return GifExportStats(
                sampledFrames: sampledFrames,
                writtenFrames: writtenFrames,
                outputURL: outputURL
            )
        }.value
    }

    private static func makeCGImage(from pixelBuffer: CVPixelBuffer, colorSpace: CGColorSpace) -> CGImage? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0, let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }

        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let provider = CGDataProvider(dataInfo: nil, data: baseAddress, size: bytesPerRow * height, releaseData: { _, _, _ in }),
              let temp = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ),
              let copyCtx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo
              ) else {
            return nil
        }

        copyCtx.draw(temp, in: CGRect(x: 0, y: 0, width: width, height: height))
        return copyCtx.makeImage()
    }

    private static func lumaFingerprint(from image: CGImage, graySpace: CGColorSpace) -> [UInt8] {
        let w = 32
        let h = 18
        var buffer = [UInt8](repeating: 0, count: w * h)
        if let ctx = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: graySpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) {
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return buffer
    }

    private static func meanAbsoluteDiff(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let count = min(a.count, b.count)
        guard count > 0 else { return 255.0 }
        var total = 0
        for i in 0..<count {
            total += abs(Int(a[i]) - Int(b[i]))
        }
        return Double(total) / Double(count)
    }
}
