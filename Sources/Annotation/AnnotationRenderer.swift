import AppKit
import CoreGraphics
import CoreImage

public enum AnnotationRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Builds a pixelated version of `baseImage` once per mosaic brush size for crisp, lag-free rendering.
    public static func makeMosaicImage(from baseImage: CGImage, blockScale: CGFloat = 14.0) -> CGImage? {
        let input = CIImage(cgImage: baseImage)
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(max(8.0, blockScale), forKey: kCIInputScaleKey)
        guard let output = filter.outputImage else { return nil }
        let cropped = output.cropped(to: input.extent)
        return ciContext.createCGImage(cropped, from: input.extent)
    }

    /// Renders all items in `document` plus an optional in-progress draft item into `ctx`.
    /// Expects `ctx` to be in flipped top-left logical coordinates `(0...canvasSize.width, 0...canvasSize.height)`
    /// with `NSGraphicsContext.current?.isFlipped == true`.
    public static func renderAll(
        items: [AnnotationItem],
        draft: AnnotationItem? = nil,
        in ctx: CGContext,
        mosaicImage: CGImage?,
        canvasSize: CGSize
    ) {
        for item in items {
            render(item: item, in: ctx, mosaicImage: mosaicImage, canvasSize: canvasSize)
        }
        if let draft {
            render(item: draft, in: ctx, mosaicImage: mosaicImage, canvasSize: canvasSize)
        }
    }

    public static func render(
        item: AnnotationItem,
        in ctx: CGContext,
        mosaicImage: CGImage?,
        canvasSize: CGSize
    ) {
        switch item {
        case let .rect(rect, style):
            let normalized = rect.standardized
            guard normalized.width >= 1, normalized.height >= 1 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(style.color.cgColor)
            ctx.setLineWidth(style.strokeWidth)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            let radius = min(3.0, min(normalized.width, normalized.height) * 0.15)
            let path = CGPath(roundedRect: normalized, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()

        case let .ellipse(rect, style):
            let normalized = rect.standardized
            guard normalized.width >= 1, normalized.height >= 1 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(style.color.cgColor)
            ctx.setLineWidth(style.strokeWidth)
            ctx.strokeEllipse(in: normalized)
            ctx.restoreGState()

        case let .line(start, end, style):
            guard hypot(end.x - start.x, end.y - start.y) >= 1 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(style.color.cgColor)
            ctx.setLineWidth(style.strokeWidth)
            ctx.setLineCap(.round)
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()
            ctx.restoreGState()

        case let .arrow(start, end, style):
            drawArrow(from: start, to: end, style: style, in: ctx)

        case let .freehand(points, style):
            drawFreehand(points: points, style: style, in: ctx)

        case let .mosaic(points, brushSize):
            drawMosaic(points: points, brushSize: brushSize, mosaicImage: mosaicImage, canvasSize: canvasSize, in: ctx)

        case let .text(origin, content, style):
            drawText(content, at: origin, style: style, maxWidth: max(80, canvasSize.width - origin.x - 8))

        case let .signature(placed):
            drawSignature(placed, in: ctx)
        }
    }

    /// Renders a placed vector signature inside its logical `rect` with calligraphic velocity weighting.
    public static func drawSignature(_ placed: PlacedSignature, in ctx: CGContext) {
        let normalizedRect = placed.rect.standardized
        guard normalizedRect.width >= 2, normalizedRect.height >= 2, !placed.strokes.isEmpty else { return }
        // Scale base ink width proportionally with signature box size while respecting user thickness control
        let sizeFactor = max(0.45, min(normalizedRect.height / 54.0, 4.0))
        let baseWidth = max(1.0, placed.strokeWidth * 0.82 * sizeFactor)
        drawSignatureStrokes(
            placed.strokes,
            in: normalizedRect,
            color: placed.color.cgColor,
            baseStrokeWidth: baseWidth,
            ctx: ctx
        )
    }

    /// Reusable high-resolution vector signature renderer shared by the canvas, export pipeline, and UI previews.
    public static func drawSignatureStrokes(
        _ strokes: [SignatureStroke],
        in rect: CGRect,
        color: CGColor,
        baseStrokeWidth: CGFloat,
        ctx: CGContext
    ) {
        guard rect.width >= 1, rect.height >= 1, !strokes.isEmpty else { return }
        let inset = min(baseStrokeWidth * 0.75, min(rect.width, rect.height) * 0.12)
        let drawRect = rect.insetBy(dx: inset, dy: inset)
        guard drawRect.width >= 1, drawRect.height >= 1 else { return }

        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        func mapped(_ p: SignaturePoint) -> CGPoint {
            CGPoint(
                x: drawRect.minX + p.x * drawRect.width,
                y: drawRect.minY + p.y * drawRect.height
            )
        }

        for stroke in strokes where !stroke.points.isEmpty {
            let pts = stroke.points
            if pts.count == 1 {
                let c = mapped(pts[0])
                let r = max(0.8, baseStrokeWidth * pts[0].widthFactor * 0.55)
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                continue
            }

            if pts.count == 2 {
                let p0 = mapped(pts[0])
                let p1 = mapped(pts[1])
                let w = max(0.8, baseStrokeWidth * (pts[0].widthFactor + pts[1].widthFactor) * 0.5)
                ctx.setLineWidth(w)
                ctx.beginPath()
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()
                continue
            }

            // Draw smooth quadratic midpoint segments with per-segment calligraphic width modulation
            var prevMid = mapped(pts[0])
            for i in 1..<pts.count {
                let prev = mapped(pts[i - 1])
                let curr = mapped(pts[i])
                let nextMid = (i == pts.count - 1)
                    ? curr
                    : CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                let segWeight = (pts[i - 1].widthFactor + pts[i].widthFactor) * 0.5
                ctx.setLineWidth(max(0.75, baseStrokeWidth * segWeight))
                ctx.beginPath()
                ctx.move(to: prevMid)
                ctx.addQuadCurve(to: nextMid, control: prev)
                ctx.strokePath()
                prevMid = nextMid
            }
        }

        ctx.restoreGState()
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, style: AnnotationStyle, in ctx: CGContext) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 3 else { return }

        let angle = atan2(dy, dx)
        let headLength = min(length * 0.48, max(12.0, style.strokeWidth * 3.8 + 5.0))
        let headWidth = headLength * 0.68
        let shaftTailWidth = max(1.2, style.strokeWidth * 0.55)
        let shaftNeckWidth = max(2.2, style.strokeWidth * 1.15)

        let neckDistance = max(0, length - headLength * 0.72)
        let ux = cos(angle)
        let uy = sin(angle)
        let nx = -uy
        let ny = ux

        let neckCenter = CGPoint(x: start.x + ux * neckDistance, y: start.y + uy * neckDistance)
        let headBaseCenter = CGPoint(x: start.x + ux * (length - headLength), y: start.y + uy * (length - headLength))

        let tailLeft = CGPoint(x: start.x + nx * (shaftTailWidth / 2), y: start.y + ny * (shaftTailWidth / 2))
        let tailRight = CGPoint(x: start.x - nx * (shaftTailWidth / 2), y: start.y - ny * (shaftTailWidth / 2))
        let neckLeft = CGPoint(x: neckCenter.x + nx * (shaftNeckWidth / 2), y: neckCenter.y + ny * (shaftNeckWidth / 2))
        let neckRight = CGPoint(x: neckCenter.x - nx * (shaftNeckWidth / 2), y: neckCenter.y - ny * (shaftNeckWidth / 2))
        let wingLeft = CGPoint(x: headBaseCenter.x + nx * (headWidth / 2), y: headBaseCenter.y + ny * (headWidth / 2))
        let wingRight = CGPoint(x: headBaseCenter.x - nx * (headWidth / 2), y: headBaseCenter.y - ny * (headWidth / 2))

        ctx.saveGState()
        ctx.setFillColor(style.color.cgColor)
        ctx.beginPath()
        ctx.move(to: tailLeft)
        ctx.addLine(to: neckLeft)
        ctx.addLine(to: wingLeft)
        ctx.addLine(to: end)
        ctx.addLine(to: wingRight)
        ctx.addLine(to: neckRight)
        ctx.addLine(to: tailRight)
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawFreehand(points: [CGPoint], style: AnnotationStyle, in ctx: CGContext) {
        guard !points.isEmpty else { return }
        ctx.saveGState()
        ctx.setStrokeColor(style.color.cgColor)
        ctx.setFillColor(style.color.cgColor)
        ctx.setLineWidth(style.strokeWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if points.count == 1 {
            let r = style.strokeWidth / 2
            ctx.fillEllipse(in: CGRect(x: points[0].x - r, y: points[0].y - r, width: r * 2, height: r * 2))
            ctx.restoreGState()
            return
        }

        ctx.beginPath()
        ctx.move(to: points[0])
        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let mid = CGPoint(x: (prev.x + curr.x) / 2, y: (prev.y + curr.y) / 2)
            ctx.addQuadCurve(to: mid, control: prev)
        }
        if let last = points.last {
            ctx.addLine(to: last)
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawMosaic(
        points: [CGPoint],
        brushSize: CGFloat,
        mosaicImage: CGImage?,
        canvasSize: CGSize,
        in ctx: CGContext
    ) {
        guard !points.isEmpty else { return }

        let strokePath = CGMutablePath()
        if points.count == 1 {
            let r = brushSize / 2
            strokePath.addEllipse(in: CGRect(x: points[0].x - r, y: points[0].y - r, width: brushSize, height: brushSize))
        } else {
            let raw = CGMutablePath()
            raw.move(to: points[0])
            for p in points.dropFirst() {
                raw.addLine(to: p)
            }
            let stroked = raw.copy(
                strokingWithWidth: brushSize,
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 4
            )
            strokePath.addPath(stroked)
        }

        ctx.saveGState()
        ctx.addPath(strokePath)
        ctx.clip()

        if let mosaicImage {
            // Context is flipped (y-down); temporarily unflip so CGImage draws right-side up.
            ctx.translateBy(x: 0, y: canvasSize.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(mosaicImage, in: CGRect(origin: .zero, size: canvasSize))
        } else {
            // Fallback checker fill if no mosaic image available.
            ctx.setFillColor(NSColor(white: 0.25, alpha: 0.85).cgColor)
            ctx.fill(CGRect(origin: .zero, size: canvasSize))
        }
        ctx.restoreGState()
    }

    private static func drawText(_ text: String, at origin: CGPoint, style: AnnotationStyle, maxWidth: CGFloat) {
        guard !text.isEmpty else { return }
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2.0
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: style.fontSize, weight: .semibold),
            .foregroundColor: style.color.nsColor,
            .shadow: shadow,
            .paragraphStyle: paragraph,
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let bounding = attrStr.boundingRect(
            with: NSSize(width: max(80, maxWidth), height: 2000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let drawRect = CGRect(
            x: origin.x,
            y: origin.y,
            width: ceil(bounding.width) + 4,
            height: ceil(bounding.height) + 4
        )
        attrStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    /// Exports `baseImage` composited with all annotations in `document` at full native pixel resolution.
    public static func exportAnnotatedImage(
        baseImage: CGImage,
        document: AnnotationDocument,
        logicalSize: CGSize
    ) -> CGImage? {
        let width = baseImage.width
        let height = baseImage.height
        guard width > 0, height > 0 else { return nil }

        let targetLogicalSize = CGSize(
            width: logicalSize.width > 0 ? logicalSize.width : CGFloat(width),
            height: logicalSize.height > 0 ? logicalSize.height : CGFloat(height)
        )

        let colorSpace = baseImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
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

        ctx.interpolationQuality = .high
        ctx.draw(baseImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        if document.items.isEmpty {
            return ctx.makeImage()
        }

        let hasMosaic = document.items.contains {
            if case .mosaic = $0 { return true }
            return false
        }
        let mosaicImage = hasMosaic ? makeMosaicImage(from: baseImage, blockScale: 18.0) : nil

        let scaleX = CGFloat(width) / targetLogicalSize.width
        let scaleY = CGFloat(height) / targetLogicalSize.height

        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scaleX, y: -scaleY)

        let previousNSContext = NSGraphicsContext.current
        let nsContext = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.current = nsContext

        renderAll(
            items: document.items,
            draft: nil,
            in: ctx,
            mosaicImage: mosaicImage,
            canvasSize: targetLogicalSize
        )

        NSGraphicsContext.current = previousNSContext
        ctx.restoreGState()

        return ctx.makeImage()
    }
}
