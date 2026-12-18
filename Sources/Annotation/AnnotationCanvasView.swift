import AppKit
import CoreGraphics

/// Interactive flipped AppKit view (top-left origin) supporting vector shapes,
/// freehand ink, live pixel mosaic, and inline IME-compatible text editing.
@MainActor
public final class AnnotationCanvasView: NSView, NSTextViewDelegate {
    public var activeTool: AnnotationTool? {
        didSet {
            if oldValue != activeTool {
                cancelActiveDrawingIfNeeded()
            }
            if oldValue == .text && activeTool != .text {
                commitActiveTextIfNeeded()
            }
            window?.invalidateCursorRects(for: self)
        }
    }

    public var currentStyle = AnnotationStyle() {
        didSet {
            applyCurrentStyleToActiveTextView()
        }
    }

    /// Optional zoom-independent logical coordinate space used for storing and rendering annotations.
    /// When `nil`, falls back to `bounds.size` (1:1 behavior used by the live freeze capture overlay).
    public var referenceSize: CGSize? {
        didSet {
            needsDisplay = true
        }
    }

    public var effectiveReferenceSize: CGSize {
        if let ref = referenceSize, ref.width > 0, ref.height > 0 {
            return ref
        }
        return bounds.size
    }

    public var document = AnnotationDocument() {
        didSet {
            guard !suppressDocumentCallback else { return }
            onDocumentChanged?(document)
            needsDisplay = true
        }
    }

    public var onDocumentChanged: ((AnnotationDocument) -> Void)?
    public var onCancelTextRequested: (() -> Void)?
    /// Fires with `true` while the user is actively dragging a stroke/shape (line, rect, ellipse, arrow, freehand, mosaic)
    /// and `false` once the stroke finishes or is cancelled.
    public var onDrawingStateChanged: ((Bool) -> Void)?

    private var baseImage: CGImage?
    private var mosaicPreviewImage: CGImage?
    private var showsBaseImage: Bool
    private var suppressDocumentCallback = false

    private var dragStart: CGPoint?
    private var currentPoints: [CGPoint] = []
    private var draftItem: AnnotationItem?
    private var isActivelyDrawing = false

    private var textScrollView: NSScrollView?
    private var activeTextView: InlineAnnotationTextView?
    private var textOrigin: CGPoint = .zero

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public init(frame: NSRect = .zero, showsBaseImage: Bool = false) {
        self.showsBaseImage = showsBaseImage
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setBaseImage(_ image: CGImage?) {
        baseImage = image
        if let image {
            mosaicPreviewImage = AnnotationRenderer.makeMosaicImage(from: image, blockScale: 16.0)
        } else {
            mosaicPreviewImage = nil
        }
        needsDisplay = true
    }

    /// Replaces the annotation document without firing `onDocumentChanged`, used by unified undo/redo history.
    public func setDocumentSilently(_ newDocument: AnnotationDocument) {
        cancelActiveTextIfNeeded()
        suppressDocumentCallback = true
        document = newDocument
        suppressDocumentCallback = false
        needsDisplay = true
    }

    public var isEditingText: Bool {
        activeTextView != nil
    }

    public func undo() {
        commitActiveTextIfNeeded()
        if document.undo() != nil {
            onDocumentChanged?(document)
            needsDisplay = true
        }
    }

    public func redo() {
        commitActiveTextIfNeeded()
        if document.redo() != nil {
            onDocumentChanged?(document)
            needsDisplay = true
        }
    }

    public func commitActiveTextIfNeeded() {
        guard let tv = activeTextView, let scroll = textScrollView else { return }
        let rawText = tv.string.trimmingCharacters(in: .newlines)
        let origin = textOrigin
        let style = currentStyle

        scroll.removeFromSuperview()
        textScrollView = nil
        activeTextView = nil

        if !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            document.push(.text(origin: origin, content: rawText, style: style))
            onDocumentChanged?(document)
        }
        needsDisplay = true
    }

    public func cancelActiveTextIfNeeded() {
        guard let scroll = textScrollView else { return }
        scroll.removeFromSuperview()
        textScrollView = nil
        activeTextView = nil
        needsDisplay = true
    }

    public func cancelActiveDrawingIfNeeded() {
        guard dragStart != nil || draftItem != nil || isActivelyDrawing else { return }
        draftItem = nil
        dragStart = nil
        currentPoints = []
        setDrawingActive(false)
        needsDisplay = true
    }

    private func setDrawingActive(_ active: Bool) {
        guard isActivelyDrawing != active else { return }
        isActivelyDrawing = active
        onDrawingStateChanged?(active)
    }

    public override func resetCursorRects() {
        if activeTool != nil {
            addCursorRect(bounds, cursor: activeTool == .text ? .iBeam : .crosshair)
        } else {
            super.resetCursorRects()
        }
    }

    private var displayScaleX: CGFloat {
        let ref = effectiveReferenceSize
        guard ref.width > 0, bounds.width > 0 else { return 1.0 }
        return bounds.width / ref.width
    }

    private var displayScaleY: CGFloat {
        let ref = effectiveReferenceSize
        guard ref.height > 0, bounds.height > 0 else { return 1.0 }
        return bounds.height / ref.height
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if showsBaseImage, let baseImage {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(baseImage, in: bounds)
            ctx.restoreGState()
        }

        let ref = effectiveReferenceSize
        guard ref.width > 0, ref.height > 0 else { return }

        ctx.saveGState()
        ctx.scaleBy(x: displayScaleX, y: displayScaleY)
        AnnotationRenderer.renderAll(
            items: document.items,
            draft: draftItem,
            in: ctx,
            mosaicImage: mosaicPreviewImage,
            canvasSize: ref
        )
        ctx.restoreGState()
    }

    public override func mouseDown(with event: NSEvent) {
        guard let tool = activeTool else {
            super.mouseDown(with: event)
            return
        }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let point = toClampedLogicalPoint(viewPoint)

        if tool == .text {
            if activeTextView != nil {
                commitActiveTextIfNeeded()
            } else {
                beginTextEditing(at: point)
            }
            return
        }

        commitActiveTextIfNeeded()
        dragStart = point
        currentPoints = [point]
        setDrawingActive(true)
        updateDraftItem(tool: tool, start: point, current: point, shiftPressed: event.modifierFlags.contains(.shift))
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let tool = activeTool, tool != .text, let start = dragStart else {
            super.mouseDragged(with: event)
            return
        }
        let current = toClampedLogicalPoint(convert(event.locationInWindow, from: nil))
        if tool == .freehand || tool == .mosaic {
            if let last = currentPoints.last {
                if hypot(current.x - last.x, current.y - last.y) >= 2.0 {
                    currentPoints.append(current)
                }
            } else {
                currentPoints.append(current)
            }
        }
        updateDraftItem(tool: tool, start: start, current: current, shiftPressed: event.modifierFlags.contains(.shift))
    }

    public override func mouseUp(with event: NSEvent) {
        guard let tool = activeTool, tool != .text, let start = dragStart else {
            super.mouseUp(with: event)
            return
        }
        let end = toClampedLogicalPoint(convert(event.locationInWindow, from: nil))
        if tool == .freehand {
            if let last = currentPoints.last {
                if hypot(end.x - last.x, end.y - last.y) >= 1.5 {
                    currentPoints.append(end)
                }
            } else {
                currentPoints.append(end)
            }
            let pointsToProcess = currentPoints
            let styleSnapshot = currentStyle
            if !pointsToProcess.isEmpty {
                switch StrokePathProcessor.process(points: pointsToProcess, style: styleSnapshot) {
                case let .smoothedFreehand(item):
                    document.push(item)
                }
                onDocumentChanged?(document)
            }
        } else {
            updateDraftItem(tool: tool, start: start, current: end, shiftPressed: event.modifierFlags.contains(.shift))

            if let draftItem, isMeaningful(item: draftItem) {
                document.push(draftItem)
                onDocumentChanged?(document)
            }
        }
        self.draftItem = nil
        self.dragStart = nil
        self.currentPoints = []
        setDrawingActive(false)
        needsDisplay = true
    }

    private func beginTextEditing(at logicalPoint: CGPoint) {
        let ref = effectiveReferenceSize
        let clampedOrigin = CGPoint(
            x: min(max(4, logicalPoint.x), max(4, ref.width - 80)),
            y: min(max(4, logicalPoint.y), max(4, ref.height - 28))
        )
        textOrigin = clampedOrigin

        let scaleX = displayScaleX
        let scaleY = displayScaleY
        let fontScale = (scaleX + scaleY) * 0.5
        let displayFontSize = max(8.0, currentStyle.fontSize * fontScale)

        let initialLogicalWidth = min(320, max(120, ref.width - clampedOrigin.x - 8))
        let initialLogicalHeight = max(28, currentStyle.fontSize + 12)
        let boxRect = NSRect(
            x: clampedOrigin.x * scaleX,
            y: clampedOrigin.y * scaleY,
            width: initialLogicalWidth * scaleX,
            height: initialLogicalHeight * scaleY
        )

        let tv = InlineAnnotationTextView(frame: NSRect(origin: .zero, size: boxRect.size))
        let attrs = makeInlineTextAttributes(fontSize: displayFontSize, style: currentStyle)
        tv.font = attrs[.font] as? NSFont
        tv.textColor = currentStyle.color.nsColor
        tv.typingAttributes = attrs
        tv.insertionPointColor = DarkroomTheme.nsAccentAmber
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.isRichText = false
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainerInset = NSSize(width: 0, height: 0)
        tv.delegate = self

        tv.onCommit = { [weak self] in
            self?.commitActiveTextIfNeeded()
        }
        tv.onCancel = { [weak self] in
            self?.cancelActiveTextIfNeeded()
        }

        // Completely transparent text container — no dark backdrop or border, only text and insertion cursor.
        let scroll = NSScrollView(frame: boxRect)
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        scroll.contentView.drawsBackground = false
        scroll.contentView.backgroundColor = .clear
        scroll.wantsLayer = true
        scroll.layer?.backgroundColor = NSColor.clear.cgColor
        scroll.layer?.borderWidth = 0
        scroll.documentView = tv

        addSubview(scroll)
        textScrollView = scroll
        activeTextView = tv
        window?.makeFirstResponder(tv)
    }

    private func makeInlineTextAttributes(fontSize: CGFloat, style: AnnotationStyle) -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2.0
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping

        return [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: style.color.nsColor,
            .shadow: shadow,
            .paragraphStyle: paragraph,
        ]
    }

    private func applyCurrentStyleToActiveTextView() {
        guard let tv = activeTextView else { return }
        let fontScale = (displayScaleX + displayScaleY) * 0.5
        let displayFontSize = max(8.0, currentStyle.fontSize * fontScale)
        let attrs = makeInlineTextAttributes(fontSize: displayFontSize, style: currentStyle)
        tv.font = attrs[.font] as? NSFont
        tv.textColor = currentStyle.color.nsColor
        tv.typingAttributes = attrs
        if let storage = tv.textStorage, storage.length > 0 {
            storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
        }
        resizeActiveTextScrollView()
    }

    public func textDidChange(_ notification: Notification) {
        resizeActiveTextScrollView()
    }

    private func resizeActiveTextScrollView() {
        guard let tv = activeTextView, let scroll = textScrollView,
              let layoutManager = tv.layoutManager, let textContainer = tv.textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let fontScale = (displayScaleX + displayScaleY) * 0.5
        let minHeight = max(22.0, currentStyle.fontSize * fontScale + 10)
        let neededHeight = max(minHeight, ceil(used.height) + 6)
        let maxHeight = max(40, bounds.height - scroll.frame.origin.y - 6)
        var frame = scroll.frame
        frame.size.height = min(neededHeight, maxHeight)
        scroll.frame = frame
    }

    private func updateDraftItem(tool: AnnotationTool, start: CGPoint, current: CGPoint, shiftPressed: Bool) {
        switch tool {
        case .rectangle:
            let rect = constrainedRect(from: start, to: current, square: shiftPressed)
            draftItem = .rect(rect, currentStyle)
        case .ellipse:
            let rect = constrainedRect(from: start, to: current, square: shiftPressed)
            draftItem = .ellipse(rect, currentStyle)
        case .line:
            let end = shiftPressed ? snappedPoint(from: start, to: current) : current
            draftItem = .line(start, end, currentStyle)
        case .arrow:
            let end = shiftPressed ? snappedPoint(from: start, to: current) : current
            draftItem = .arrow(start, end, currentStyle)
        case .freehand:
            draftItem = .freehand(currentPoints, currentStyle)
        case .mosaic:
            let brushSize = max(8.0, currentStyle.strokeWidth * 4.5)
            draftItem = .mosaic(currentPoints, brushSize: brushSize)
        case .text:
            break
        }
        needsDisplay = true
    }

    private func constrainedRect(from start: CGPoint, to end: CGPoint, square: Bool) -> CGRect {
        var dx = end.x - start.x
        var dy = end.y - start.y
        if square {
            let side = max(abs(dx), abs(dy))
            dx = dx >= 0 ? side : -side
            dy = dy >= 0 ? side : -side
        }
        return CGRect(x: start.x, y: start.y, width: dx, height: dy).standardized
    }

    private func snappedPoint(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let angle = atan2(dy, dx)
        let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
        let dist = hypot(dx, dy)
        return CGPoint(x: start.x + cos(snapped) * dist, y: start.y + sin(snapped) * dist)
    }

    private func isMeaningful(item: AnnotationItem) -> Bool {
        switch item {
        case let .rect(r, _), let .ellipse(r, _):
            return r.width >= 3 && r.height >= 3
        case let .line(a, b, _), let .arrow(a, b, _):
            return hypot(b.x - a.x, b.y - a.y) >= 4
        case let .freehand(pts, _), let .mosaic(pts, _):
            return !pts.isEmpty
        case let .text(_, content, _):
            return !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func toClampedLogicalPoint(_ viewPoint: CGPoint) -> CGPoint {
        let ref = effectiveReferenceSize
        let sx = displayScaleX
        let sy = displayScaleY
        let lx = sx > 0 ? viewPoint.x / sx : viewPoint.x
        let ly = sy > 0 ? viewPoint.y / sy : viewPoint.y
        return CGPoint(
            x: min(max(0, lx), ref.width),
            y: min(max(0, ly), ref.height)
        )
    }

    // Exposed for unit tests inspecting transparent text editing container properties.
    internal var activeTextScrollViewForTesting: NSScrollView? { textScrollView }
    internal var activeTextViewForTesting: NSTextView? { activeTextView }
}

private final class InlineAnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "a":
                selectAll(nil)
                return true
            case "c":
                copy(nil)
                return true
            case "v":
                pasteAsPlainText(nil)
                return true
            case "x":
                cut(nil)
                return true
            case "z":
                undoManager?.undo()
                return true
            default:
                break
            }
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            undoManager?.redo()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onCancel?()
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76) && event.modifierFlags.contains(.command) { // Cmd+Return
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }
}
