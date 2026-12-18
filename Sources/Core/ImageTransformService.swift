import CoreGraphics
import Foundation

public enum ImageRotationDirection: Sendable {
    case counterClockwise90
    case clockwise90
}

public enum ImageTransformService {
    public static let minimumCropPixels: CGFloat = 8.0

    /// Losslessly rotates `image` by 90 degrees left (CCW) or right (CW), swapping width and height.
    public static func rotate90(_ image: CGImage, direction: ImageRotationDirection) -> CGImage? {
        let srcW = image.width
        let srcH = image.height
        guard srcW > 0, srcH > 0 else { return nil }

        let dstW = srcH
        let dstH = srcW

        let colorSpace = normalizedColorSpace(for: image)
        guard let ctx = CGContext(
            data: nil,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .none
        ctx.saveGState()
        switch direction {
        case .clockwise90:
            // CGContext has bottom-left origin; clockwise visually is -90 degrees in standard math coordinates.
            ctx.translateBy(x: 0, y: CGFloat(dstH))
            ctx.rotate(by: -.pi / 2)
        case .counterClockwise90:
            // Counter-clockwise visually is +90 degrees in standard math coordinates.
            ctx.translateBy(x: CGFloat(dstW), y: 0)
            ctx.rotate(by: .pi / 2)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: srcW, height: srcH))
        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// Crops `image` using a pixel rect in top-left origin coordinates (`x` right, `y` down),
    /// matching `CGImage.cropping(to:)` conventions.
    public static func crop(_ image: CGImage, toTopLeftPixelRect rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let clamped = rect.standardized.integral.intersection(bounds)
        guard clamped.width >= minimumCropPixels, clamped.height >= minimumCropPixels else {
            return nil
        }
        return image.cropping(to: clamped)
    }

    /// Converts a normalized crop rect in `[0, 1] x [0, 1]` (top-left origin) into clamped top-left pixel coordinates.
    public static func pixelRect(fromNormalized normalized: CGRect, imageSize: CGSize) -> CGRect {
        let norm = normalized.standardized
        let minX = max(0, min(1, norm.minX))
        let minY = max(0, min(1, norm.minY))
        let maxX = max(minX, min(1, norm.maxX))
        let maxY = max(minY, min(1, norm.maxY))

        let x = (minX * imageSize.width).rounded()
        let y = (minY * imageSize.height).rounded()
        let right = (maxX * imageSize.width).rounded()
        let bottom = (maxY * imageSize.height).rounded()

        let width = max(1, min(imageSize.width - x, right - x))
        let height = max(1, min(imageSize.height - y, bottom - y))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func normalizedColorSpace(for image: CGImage) -> CGColorSpace {
        if let cs = image.colorSpace, cs.model == .rgb {
            return cs
        }
        return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }
}
