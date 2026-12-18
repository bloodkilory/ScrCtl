import CoreGraphics
import Testing
@testable import ScrCtl

struct RecordingCompressionConfigTests {
    @Test func enforcesEvenDimensionsForOddSelection() {
        let spec = RecordingCompressionConfig.computeVideoSettings(
            sourcePixelSize: CGSize(width: 973, height: 413),
            preset: .socialBalanced
        )
        #expect(spec.width % 2 == 0)
        #expect(spec.height % 2 == 0)
        #expect(spec.width >= 16)
        #expect(spec.height >= 16)
        #expect(spec.fps == 30)
        #expect(spec.bitRate >= 1_200_000 && spec.bitRate <= 4_500_000)
    }

    @Test func downscalesLargeRetinaDisplayToSocialLongEdgeCap() {
        // 5K display (5120x2880) -> socialBalanced caps long edge to 1920
        let spec = RecordingCompressionConfig.computeVideoSettings(
            sourcePixelSize: CGSize(width: 5120, height: 2880),
            preset: .socialBalanced
        )
        #expect(spec.width == 1920)
        #expect(spec.height == 1080)
        #expect(spec.bitRate <= 4_500_000)
    }

    @Test func highDefinitionPresetAllowsUpTo2560AndHigherBitrate() {
        let social = RecordingCompressionConfig.computeVideoSettings(
            sourcePixelSize: CGSize(width: 3840, height: 2160),
            preset: .socialBalanced
        )
        let hd = RecordingCompressionConfig.computeVideoSettings(
            sourcePixelSize: CGSize(width: 3840, height: 2160),
            preset: .highDefinition
        )
        #expect(hd.width == 2560)
        #expect(hd.height == 1440)
        #expect(hd.bitRate > social.bitRate)
        #expect(hd.bitRate <= 8_000_000)
    }

    @Test func gifEncodingSpecComputesEvenDimensionsAndPresetFPS() {
        let social = RecordingCompressionConfig.computeGifSettings(
            sourcePixelSize: CGSize(width: 3840, height: 2160),
            preset: .socialBalanced,
            maxDurationSeconds: 30
        )
        #expect(social.width == 960)
        #expect(social.height == 540)
        #expect(social.fps == 12.0)
        #expect(social.maxDurationSeconds == 30)

        let hd = RecordingCompressionConfig.computeGifSettings(
            sourcePixelSize: CGSize(width: 3840, height: 2160),
            preset: .highDefinition,
            maxDurationSeconds: 60
        )
        #expect(hd.width == 1120)
        #expect(hd.height == 630)
        #expect(hd.fps == 15.0)
        #expect(hd.maxDurationSeconds == 60)

        let smallOdd = RecordingCompressionConfig.computeGifSettings(
            sourcePixelSize: CGSize(width: 413, height: 305),
            preset: .socialBalanced
        )
        #expect(smallOdd.width == 412)
        #expect(smallOdd.height == 304)
        #expect(smallOdd.width % 2 == 0 && smallOdd.height % 2 == 0)
    }
}
