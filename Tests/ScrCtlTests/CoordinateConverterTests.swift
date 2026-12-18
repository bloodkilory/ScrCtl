import CoreGraphics
import Testing
@testable import ScrCtl

struct CoordinateConverterTests {
    @Test func appKitAndCGRoundTripPrimaryDisplay() {
        let primaryHeight: CGFloat = 1080
        let appKitRect = CGRect(x: 120, y: 200, width: 400, height: 300)
        let cgRect = CoordinateConverter.appKitToCG(appKitRect, primaryDisplayHeight: primaryHeight)
        #expect(cgRect == CGRect(x: 120, y: 580, width: 400, height: 300))

        let roundTrip = CoordinateConverter.cgToAppKit(cgRect, primaryDisplayHeight: primaryHeight)
        #expect(roundTrip == appKitRect)
    }

    @Test func appKitAndCGConversionOnSecondaryDisplayAbovePrimary() {
        let primaryHeight: CGFloat = 900
        // Secondary monitor sits directly above primary monitor: AppKit y in [900, 1980] -> CG y in [-1080, 0]
        let appKitRect = CGRect(x: 50, y: 1100, width: 300, height: 200)
        let cgRect = CoordinateConverter.appKitToCG(appKitRect, primaryDisplayHeight: primaryHeight)
        #expect(cgRect == CGRect(x: 50, y: -400, width: 300, height: 200))

        let back = CoordinateConverter.cgToAppKit(cgRect, primaryDisplayHeight: primaryHeight)
        #expect(back == appKitRect)
    }

    @Test func cgGlobalToDisplayLocalClampsToDisplayBounds() {
        let displayCGFrame = CGRect(x: 1920, y: 0, width: 2560, height: 1440)
        let globalSelection = CGRect(x: 2020, y: 140, width: 800, height: 600)
        let local = CoordinateConverter.cgGlobalToDisplayLocal(globalSelection, displayCGFrame: displayCGFrame)
        #expect(local == CGRect(x: 100, y: 140, width: 800, height: 600))
    }

    @Test func viewLocalToImagePixelsRetina2x() {
        // View is 1000x500pt (y=0 at bottom); Image is 2000x1000px (y=0 at top)
        let viewRect = CGRect(x: 100, y: 300, width: 200, height: 150) // top edge is y=450 -> 50pt from top -> 100px from top
        let pxRect = CoordinateConverter.viewLocalToImagePixels(
            viewRect,
            viewSize: CGSize(width: 1000, height: 500),
            imageSize: CGSize(width: 2000, height: 1000)
        )
        #expect(pxRect == CGRect(x: 200, y: 100, width: 400, height: 300))
    }
}
