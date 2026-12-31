import AppKit
import CoreGraphics

public enum CropAspectRatio: String, CaseIterable, Identifiable, Sendable {
    case free
    case square
    case fourThree
    case sixteenNine

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .free: return L10n.tr("crop.aspect.free")
        case .square: return "1:1"
        case .fourThree: return "4:3"
        case .sixteenNine: return "16:9"
        }
    }

    /// Width / Height aspect ratio, or `nil` for unconstrained free crop.
    public var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .square: return 1.0
        case .fourThree: return 4.0 / 3.0
        case .sixteenNine: return 16.0 / 9.0
        }
    }
}

/// Interactive darkroom crop overlay placed directly above `AnnotationCanvasView`.
/// Stores the crop rectangle in normalized `[0, 1] x [0, 1]` top-left coordinates so zooming
/// the underlying canvas never causes drift.
@MainActor
public final class ImageCropOverlayView: NSView {
    public var imagePixelSize: CGSize = .zero {
        didSet { needsDisplay = true }
    }

    /// Normalized crop rectangle in `[0, 1] x [0, 1]` (top-left origin).
    public private(set) var normalizedCropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1) {
        didSet {
            onCropRectChanged?(currentPixelRect)
            needsDisplay = true
        }
    }

    public var aspectRatio: CropAspectRatio = .free {
        didSet {
            applyAspectRatioConstraint(aspectRatio)
        }
    }

    public var onCropRectChanged: ((CGRect) -> Void)?
    public var onApplyRequested: (() -> Void)?

    public override var isFlipped: Bool { true }

    public var currentPixelRect: CGRect {
        ImageTransformService.pixelRect(fromNormalized: normalizedCropRect, imageSize: imagePixelSize)
    }

    private enum DragMode {
        case none
        case move
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    private var dragMode: DragMode = .none
    private var dragStartPoint: CGPoint = .zero
    private var dragInitialNormRect: CGRect = .zero

    private let handleHitRadius: CGFloat = 12.0
    private let dimensionBadgeLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.font = DarkroomTheme.nsMonoFont(size: 11, weight: .semibold)
        label.textColor = DarkroomTheme.nsTextPrimary
        label.alignment = .center
        label.drawsBackground = false
        label.isBezeled = false
        label.isEditable = false
        label.isSelectable = false
        return label
    }()

    private let dimensionBadgeContainer: NSView = {
        let v = NSView(frame: .zero)
        v.wantsLayer = true
        v.layer?.backgroundColor = DarkroomTheme.nsSurfacePanel.withAlphaComponent(0.92).cgColor
        v.layer?.borderColor = DarkroomTheme.nsBorderHairline.cgColor
        v.layer?.borderWidth = 1
        v.layer?.cornerRadius = 5
        v.layer?.cornerCurve = .continuous
        return v
    }()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        dimensionBadgeContainer.addSubview(dimensionBadgeLabel)
        addSubview(dimensionBadgeContainer)
    }

    public override func layout() {
        super.layout()
        updateDimensionBadgeFrame()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func resetCrop() {
        aspectRatio = .free
        normalizedCropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    public func setAspectRatio(_ ratio: CropAspectRatio) {
        aspectRatio = ratio
    }

    private var viewCropRect: CGRect {
        CGRect(
            x: normalizedCropRect.minX * bounds.width,
            y: normalizedCropRect.minY * bounds.height,
            width: normalizedCropRect.width * bounds.width,
            height: normalizedCropRect.height * bounds.height
        )
    }

    private var minNormalizedWidth: CGFloat {
        guard imagePixelSize.width > 0 else { return 0.05 }
        return min(1.0, max(0.02, ImageTransformService.minimumCropPixels / imagePixelSize.width))
    }

    private var minNormalizedHeight: CGFloat {
        guard imagePixelSize.height > 0 else { return 0.05 }
        return min(1.0, max(0.02, ImageTransformService.minimumCropPixels / imagePixelSize.height))
    }

    private func applyAspectRatioConstraint(_ choice: CropAspectRatio) {
        guard let targetRatio = choice.ratio, imagePixelSize.width > 0, imagePixelSize.height > 0 else {
            needsDisplay = true
            return
        }
        // Compute maximal centered rect fitting within full image with exact pixel aspect ratio.
        let imgW = imagePixelSize.width
        let imgH = imagePixelSize.height
        let currentRatio = imgW / imgH

        let pixelW: CGFloat
        let pixelH: CGFloat
        if currentRatio > targetRatio {
            pixelH = imgH
            pixelW = imgH * targetRatio
        } else {
            pixelW = imgW
            pixelH = imgW / targetRatio
        }
        let normW = min(1.0, pixelW / imgW)
        let normH = min(1.0, pixelH / imgH)
        normalizedCropRect = CGRect(
            x: (1.0 - normW) / 2.0,
            y: (1.0 - normH) / 2.0,
            width: normW,
            height: normH
        )
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 0, bounds.height > 0 else { return }
        let crop = viewCropRect

        // 1. Darkroom scrim outside crop rect
        ctx.saveGState()
        let scrimPath = CGMutablePath()
        scrimPath.addRect(bounds)
        scrimPath.addRect(crop)
        ctx.addPath(scrimPath)
        ctx.setFillColor(NSColor(srgbRed: 0.05, green: 0.045, blue: 0.04, alpha: 0.58).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // 2. Rule-of-thirds guide grid inside crop rect
        if crop.width >= 36 && crop.height >= 36 {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
            ctx.setLineWidth(0.75)
            for i in 1...2 {
                let f = CGFloat(i) / 3.0
                let x = crop.minX + crop.width * f
                ctx.move(to: CGPoint(x: x, y: crop.minY))
                ctx.addLine(to: CGPoint(x: x, y: crop.maxY))

                let y = crop.minY + crop.height * f
                ctx.move(to: CGPoint(x: crop.minX, y: y))
                ctx.addLine(to: CGPoint(x: crop.maxX, y: y))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        // 3. Crisp outer frame border
        ctx.saveGState()
        ctx.setStrokeColor(DarkroomTheme.nsAccentAmber.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(crop.insetBy(dx: 0.75, dy: 0.75))
        ctx.restoreGState()

        // 4. Precision L-bracket corner handles + mid-edge bars
        drawHandles(around: crop, in: ctx)

        // 5. Keep floating continuous-curvature pixel dimension pill synchronized
        updateDimensionBadgeFrame()
    }

    private func drawHandles(around crop: CGRect, in ctx: CGContext) {
        let leg = min(14.0, min(crop.width, crop.height) * 0.25)
        let inset: CGFloat = 1.5
        let r = crop.insetBy(dx: inset, dy: inset)

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(3.0)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Top-left
        ctx.move(to: CGPoint(x: r.minX, y: r.minY + leg))
        ctx.addLine(to: CGPoint(x: r.minX, y: r.minY))
        ctx.addLine(to: CGPoint(x: r.minX + leg, y: r.minY))
        // Top-right
        ctx.move(to: CGPoint(x: r.maxX - leg, y: r.minY))
        ctx.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        ctx.addLine(to: CGPoint(x: r.maxX, y: r.minY + leg))
        // Bottom-left
        ctx.move(to: CGPoint(x: r.minX, y: r.maxY - leg))
        ctx.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        ctx.addLine(to: CGPoint(x: r.minX + leg, y: r.maxY))
        // Bottom-right
        ctx.move(to: CGPoint(x: r.maxX - leg, y: r.maxY))
        ctx.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        ctx.addLine(to: CGPoint(x: r.maxX, y: r.maxY - leg))
        ctx.strokePath()

        // Edge mid-bars (only when crop is wide/tall enough)
        let barHalf: CGFloat = 8.0
        ctx.setStrokeColor(DarkroomTheme.nsAccentAmber.cgColor)
        ctx.setLineWidth(2.6)
        if crop.width > 56 {
            ctx.move(to: CGPoint(x: r.midX - barHalf, y: r.minY))
            ctx.addLine(to: CGPoint(x: r.midX + barHalf, y: r.minY))
            ctx.move(to: CGPoint(x: r.midX - barHalf, y: r.maxY))
            ctx.addLine(to: CGPoint(x: r.midX + barHalf, y: r.maxY))
        }
        if crop.height > 56 {
            ctx.move(to: CGPoint(x: r.minX, y: r.midY - barHalf))
            ctx.addLine(to: CGPoint(x: r.minX, y: r.midY + barHalf))
            ctx.move(to: CGPoint(x: r.maxX, y: r.midY - barHalf))
            ctx.addLine(to: CGPoint(x: r.maxX, y: r.midY + barHalf))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func updateDimensionBadgeFrame() {
        let crop = viewCropRect
        let px = currentPixelRect
        let text = "\(Int(px.width)) × \(Int(px.height)) px"
        if dimensionBadgeLabel.stringValue != text {
            dimensionBadgeLabel.stringValue = text
        }
        dimensionBadgeLabel.sizeToFit()
        let textSize = dimensionBadgeLabel.frame.size
        let pillW = ceil(textSize.width) + 14
        let pillH = ceil(textSize.height) + 6

        var originX = crop.minX + 8
        var originY = crop.minY + 8
        if originX + pillW > bounds.width - 6 {
            originX = max(6, bounds.width - pillW - 6)
        }
        if originY + pillH > bounds.height - 6 {
            originY = max(6, bounds.height - pillH - 6)
        }

        dimensionBadgeContainer.frame = NSRect(x: originX, y: originY, width: pillW, height: pillH)
        dimensionBadgeLabel.frame = NSRect(
            x: (pillW - textSize.width) / 2,
            y: (pillH - textSize.height) / 2,
            width: textSize.width,
            height: textSize.height
        )
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 && viewCropRect.contains(pt) {
            onApplyRequested?()
            return
        }
        dragMode = hitTestDragMode(at: pt)
        dragStartPoint = pt
        dragInitialNormRect = normalizedCropRect
    }

    public override func mouseDragged(with event: NSEvent) {
        guard dragMode != .none, bounds.width > 0, bounds.height > 0 else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dx = (pt.x - dragStartPoint.x) / bounds.width
        let dy = (pt.y - dragStartPoint.y) / bounds.height

        let start = dragInitialNormRect
        let minW = minNormalizedWidth
        let minH = minNormalizedHeight

        if dragMode == .move {
            let newX = min(max(0, start.minX + dx), 1.0 - start.width)
            let newY = min(max(0, start.minY + dy), 1.0 - start.height)
            normalizedCropRect = CGRect(x: newX, y: newY, width: start.width, height: start.height)
            return
        }

        var left = start.minX
        var right = start.maxX
        var top = start.minY
        var bottom = start.maxY

        switch dragMode {
        case .topLeft:
            left = min(max(0, start.minX + dx), right - minW)
            top = min(max(0, start.minY + dy), bottom - minH)
        case .top:
            top = min(max(0, start.minY + dy), bottom - minH)
        case .topRight:
            right = max(min(1, start.maxX + dx), left + minW)
            top = min(max(0, start.minY + dy), bottom - minH)
        case .right:
            right = max(min(1, start.maxX + dx), left + minW)
        case .bottomRight:
            right = max(min(1, start.maxX + dx), left + minW)
            bottom = max(min(1, start.maxY + dy), top + minH)
        case .bottom:
            bottom = max(min(1, start.maxY + dy), top + minH)
        case .bottomLeft:
            left = min(max(0, start.minX + dx), right - minW)
            bottom = max(min(1, start.maxY + dy), top + minH)
        case .left:
            left = min(max(0, start.minX + dx), right - minW)
        case .none, .move:
            break
        }

        var candidate = CGRect(x: left, y: top, width: right - left, height: bottom - top)

        if let targetRatio = aspectRatio.ratio, imagePixelSize.width > 0, imagePixelSize.height > 0 {
            candidate = enforceAspectRatio(candidate, targetPixelRatio: targetRatio, anchorMode: dragMode, initial: start)
        }

        normalizedCropRect = candidate
    }

    public override func mouseUp(with event: NSEvent) {
        dragMode = .none
    }

    private func enforceAspectRatio(
        _ rect: CGRect,
        targetPixelRatio: CGFloat,
        anchorMode: DragMode,
        initial: CGRect
    ) -> CGRect {
        let imgAspect = imagePixelSize.width / imagePixelSize.height
        // Normalized width / normalized height needed to achieve `targetPixelRatio`:
        // (normW * imgW) / (normH * imgH) = targetPixelRatio  =>  normW / normH = targetPixelRatio / imgAspect
        let normRatio = targetPixelRatio / imgAspect
        let minW = minNormalizedWidth
        let minH = minNormalizedHeight

        var w = max(minW, rect.width)
        var h = max(minH, rect.height)

        switch anchorMode {
        case .left, .right:
            h = w / normRatio
        case .top, .bottom:
            w = h * normRatio
        default:
            if w / h > normRatio {
                h = w / normRatio
            } else {
                w = h * normRatio
            }
        }

        // Anchor opposite edge/corner depending on handle
        var x: CGFloat
        var y: CGFloat
        switch anchorMode {
        case .topLeft:
            x = initial.maxX - w
            y = initial.maxY - h
        case .topRight:
            x = initial.minX
            y = initial.maxY - h
        case .bottomLeft:
            x = initial.maxX - w
            y = initial.minY
        case .bottomRight:
            x = initial.minX
            y = initial.minY
        case .left:
            x = initial.maxX - w
            y = initial.midY - h / 2
        case .right:
            x = initial.minX
            y = initial.midY - h / 2
        case .top:
            x = initial.midX - w / 2
            y = initial.maxY - h
        case .bottom:
            x = initial.midX - w / 2
            y = initial.minY
        case .none, .move:
            x = rect.minX
            y = rect.minY
        }

        // Clamp within [0, 1] x [0, 1] while preserving exact aspect ratio
        if x < 0 {
            let overflow = -x
            x = 0
            w = max(minW, w - overflow)
            h = w / normRatio
        }
        if y < 0 {
            let overflow = -y
            y = 0
            h = max(minH, h - overflow)
            w = h * normRatio
        }
        if x + w > 1.0 {
            w = max(minW, 1.0 - x)
            h = w / normRatio
        }
        if y + h > 1.0 {
            h = max(minH, 1.0 - y)
            w = h * normRatio
        }
        if x + w > 1.0 { x = max(0, 1.0 - w) }
        if y + h > 1.0 { y = max(0, 1.0 - h) }

        return CGRect(x: x, y: y, width: min(1.0, w), height: min(1.0, h))
    }

    private func hitTestDragMode(at pt: CGPoint) -> DragMode {
        let c = viewCropRect
        let r = handleHitRadius

        func near(_ a: CGPoint, _ b: CGPoint) -> Bool {
            hypot(a.x - b.x, a.y - b.y) <= r
        }

        if near(pt, CGPoint(x: c.minX, y: c.minY)) { return .topLeft }
        if near(pt, CGPoint(x: c.maxX, y: c.minY)) { return .topRight }
        if near(pt, CGPoint(x: c.minX, y: c.maxY)) { return .bottomLeft }
        if near(pt, CGPoint(x: c.maxX, y: c.maxY)) { return .bottomRight }

        if abs(pt.y - c.minY) <= r && pt.x >= c.minX - r && pt.x <= c.maxX + r { return .top }
        if abs(pt.y - c.maxY) <= r && pt.x >= c.minX - r && pt.x <= c.maxX + r { return .bottom }
        if abs(pt.x - c.minX) <= r && pt.y >= c.minY - r && pt.y <= c.maxY + r { return .left }
        if abs(pt.x - c.maxX) <= r && pt.y >= c.minY - r && pt.y <= c.maxY + r { return .right }

        if c.contains(pt) { return .move }
        return .none
    }
}
