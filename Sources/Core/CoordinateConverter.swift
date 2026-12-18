import AppKit
import CoreGraphics

/// Pure coordinate conversion helpers across AppKit (bottom-left global),
/// CoreGraphics / ScreenCaptureKit (top-left global), display-local points, and pixel space.
public enum CoordinateConverter {
    /// Returns the height in points of the primary display (origin at `(0, 0)`).
    public static func primaryDisplayHeight() -> CGFloat {
        let mainBounds = CGDisplayBounds(CGMainDisplayID())
        if mainBounds.height > 0 {
            return mainBounds.height
        }
        return NSScreen.screens.first?.frame.height ?? 900
    }

    /// Converts an AppKit global rectangle (bottom-left origin relative to primary screen bottom)
    /// into a CoreGraphics global rectangle (top-left origin relative to primary screen top).
    public static func appKitToCG(_ rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryDisplayHeight - (rect.origin.y + rect.size.height),
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Converts a CoreGraphics global rectangle (top-left origin) into an AppKit global rectangle.
    public static func cgToAppKit(_ rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryDisplayHeight - (rect.origin.y + rect.size.height),
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Converts an AppKit global point into a CoreGraphics global point.
    public static func appKitPointToCG(_ point: CGPoint, primaryDisplayHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    /// Converts a CoreGraphics global rectangle into display-local logical points
    /// (top-left origin relative to the given display's CG bounds, as required by SCStreamConfiguration.sourceRect).
    public static func cgGlobalToDisplayLocal(_ cgRect: CGRect, displayCGFrame: CGRect) -> CGRect {
        let local = CGRect(
            x: cgRect.origin.x - displayCGFrame.origin.x,
            y: cgRect.origin.y - displayCGFrame.origin.y,
            width: cgRect.width,
            height: cgRect.height
        )
        let bounds = CGRect(origin: .zero, size: displayCGFrame.size)
        let clipped = local.intersection(bounds)
        return clipped.isNull ? .zero : clipped
    }

    /// Converts a view-local rectangle (in an unflipped AppKit view where y=0 is bottom-left)
    /// to pixel-space top-left-origin CGRect suitable for `CGImage.cropping(to:)`.
    public static func viewLocalToImagePixels(
        _ localRect: CGRect,
        viewSize: CGSize,
        imageSize: CGSize
    ) -> CGRect {
        guard viewSize.width > 0, viewSize.height > 0, imageSize.width > 0, imageSize.height > 0 else {
            return .zero
        }
        let scaleX = imageSize.width / viewSize.width
        let scaleY = imageSize.height / viewSize.height

        let pxX = localRect.origin.x * scaleX
        let pxY = (viewSize.height - (localRect.origin.y + localRect.size.height)) * scaleY
        let pxW = localRect.size.width * scaleX
        let pxH = localRect.size.height * scaleY

        let raw = CGRect(x: pxX, y: pxY, width: pxW, height: pxH)
        let bounds = CGRect(origin: .zero, size: imageSize)
        let clamped = raw.intersection(bounds).integral
        return clamped.isNull ? .zero : clamped
    }

    /// Returns the `CGDirectDisplayID` associated with an `NSScreen`.
    public static func displayID(for screen: NSScreen) -> CGDirectDisplayID {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return CGDirectDisplayID(number?.uint32Value ?? CGMainDisplayID())
    }

    /// Finds the `NSScreen` containing the majority of the given AppKit global rect.
    public static func screen(containingAppKitRect rect: CGRect) -> NSScreen? {
        var bestScreen: NSScreen?
        var bestArea: CGFloat = 0
        for screen in NSScreen.screens {
            let intersection = screen.frame.intersection(rect)
            if !intersection.isNull {
                let area = intersection.width * intersection.height
                if area > bestArea {
                    bestArea = area
                    bestScreen = screen
                }
            }
        }
        if let bestScreen {
            return bestScreen
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
    }
}
