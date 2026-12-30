import AppKit
import CoreGraphics

/// Interactive flipped AppKit view (top-left origin) supporting vector shapes,
/// freehand ink, live pixel mosaic, inline IME-compatible text editing, and
/// selectable/scalable vector signatures.
@MainActor
public final class AnnotationCanvasView: NSView, NSTextViewDelegate {
    private enum SignatureCornerHandle: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    private enum SignatureDragSession {
        case moving(index: Int, offset: CGPoint, originalItem: AnnotationItem)
        case resizing(index: Int, handle: SignatureCornerHandle, anchor: CGPoint, aspectRatio: CGFloat, originalItem: AnnotationItem)
    }

    public var activeTool: AnnotationTool? {
        didSet {
            if oldValue != activeTool {
                cancelActiveDrawingIfNeeded()
                if activeTool != .signature {
                    deselectSignature()
                }
            }
            if oldValue == .text && activeTool != .text {
                commitActiveTextIfNeeded()
            }
            window?.invalidateCursorRects(for: self)
        }
    }

    public var currentStyle = AnnotationStyle() {
        didSet {
            guard !suppressStyleSideEffects else { return }
            applyCurrentStyleToActiveTextView()
            applyCurrentStyleToSelectedSignature()
        }
    }

    /// Updates `currentStyle` without retroactively recoloring an active inline text view or selected signature.
    public func setCurrentStyleSilently(_ style: AnnotationStyle) {
        suppressStyleSideEffects = true
        currentStyle = style
        suppressStyleSideEffects = false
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
            validateSelectedSignatureIndex()
            guard !suppressDocumentCallback else { return }
            onDocumentChanged?(document)
            needsDisplay = true
        }
    }

    public var onDocumentChanged: ((AnnotationDocument) -> Void)?
    public var onCancelTextRequested: (() -> Void)?
    /// Fires with `true` while the user is actively dragging a stroke/shape (line, rect, ellipse, arrow, freehand, mosaic, signature)
    /// and `false` once the interaction finishes or is cancelled.
    public var onDrawingStateChanged: ((Bool) -> Void)?
    public var onSignatureSelectionChanged: ((PlacedSignature?) -> Void)?

    public private(set) var selectedSignatureIndex: Int?
    public var hasSelectedSignature: Bool {
        selectedPlacedSignature != nil
    }
    public var selectedPlacedSignature: PlacedSignature? {
        guard let idx = selectedSignatureIndex,
              document.items.indices.contains(idx),
              case let .signature(placed) = document.items[idx] else {
            return nil
        }
        return placed
    }

    private var baseImage: CGImage?
    private var mosaicPreviewImage: CGImage?
    private var showsBaseImage: Bool
    private var suppressDocumentCallback = false
    private var suppressStyleSideEffects = false

    private var dragStart: CGPoint?
    private var currentPoints: [CGPoint] = []
    private var draftItem: AnnotationItem?
    private var signatureDragSession: SignatureDragSession?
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
        if let sigDrag = signatureDragSession {
            switch sigDrag {
            case let .moving(index, _, originalItem),
                 let .resizing(index, _, _, _, originalItem):
                document.replaceInPlaceWithoutHistory(at: index, with: originalItem)
            }
            signatureDragSession = nil
        }
        guard dragStart != nil || draftItem != nil || isActivelyDrawing else { return }
        draftItem = nil
        dragStart = nil
        currentPoints = []
        setDrawingActive(false)
        needsDisplay = true
    }

    // MARK: - Interactive Vector Signatures

    /// Inserts a saved signature centered inside the currently visible canvas viewport (crucial for long scrolling screenshots)
    /// and immediately selects it for moving and proportional corner-handle scaling.
    @discardableResult
    public func insertSignature(_ signature: SavedSignature, preferredVisibleLogicalRect: CGRect? = nil) -> PlacedSignature? {
        guard !signature.isEmpty else { return nil }
        commitActiveTextIfNeeded()

        let ref = effectiveReferenceSize
        guard ref.width >= 20, ref.height >= 20 else { return nil }

        let targetViewport: CGRect = {
            if let preferred = preferredVisibleLogicalRect, preferred.width >= 24, preferred.height >= 24 {
                return preferred.intersection(CGRect(origin: .zero, size: ref))
            }
            let vis = visibleLogicalRect
            if vis.width >= 24, vis.height >= 24 {
                return vis
            }
            return CGRect(origin: .zero, size: ref)
        }()

        let aspect = signature.aspectRatio
        var sigW = min(max(110.0, targetViewport.width * 0.28), min(280.0, targetViewport.width * 0.65))
        var sigH = sigW / aspect
        let maxH = min(140.0, targetViewport.height * 0.34)
        if sigH > maxH {
            sigH = max(28.0, maxH)
            sigW = sigH * aspect
        }
        if sigW > ref.width - 16 {
            sigW = max(24.0, ref.width - 16)
            sigH = sigW / aspect
        }
        if sigH > ref.height - 16 {
            sigH = max(20.0, ref.height - 16)
            sigW = sigH * aspect
        }

        let originX = min(max(8.0, targetViewport.midX - sigW * 0.5), max(8.0, ref.width - sigW - 8.0))
        let originY = min(max(8.0, targetViewport.midY - sigH * 0.5), max(8.0, ref.height - sigH - 8.0))
        let rect = CGRect(x: originX, y: originY, width: sigW, height: sigH)

        let placed = PlacedSignature(
            signature: signature,
            rect: rect,
            color: currentStyle.color,
            strokeWidth: currentStyle.strokeWidth
        )
        document.push(.signature(placed))
        selectedSignatureIndex = document.items.count - 1
        onDocumentChanged?(document)
        onSignatureSelectionChanged?(placed)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        return placed
    }

    public func deselectSignature() {
        guard selectedSignatureIndex != nil else { return }
        selectedSignatureIndex = nil
        onSignatureSelectionChanged?(nil)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    @discardableResult
    public func deleteSelectedSignature() -> Bool {
        guard let idx = selectedSignatureIndex,
              document.items.indices.contains(idx),
              case .signature = document.items[idx] else {
            return false
        }
        selectedSignatureIndex = nil
        _ = document.remove(at: idx)
        onDocumentChanged?(document)
        onSignatureSelectionChanged?(nil)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        return true
    }

    /// Logical-coordinate visible viewport rect of this canvas inside its enclosing scroll view (if any).
    public var visibleLogicalRect: CGRect {
        let ref = effectiveReferenceSize
        let vis = visibleRect
        guard vis.width > 1, vis.height > 1, displayScaleX > 0, displayScaleY > 0 else {
            return CGRect(origin: .zero, size: ref)
        }
        let logical = CGRect(
            x: vis.origin.x / displayScaleX,
            y: vis.origin.y / displayScaleY,
            width: vis.width / displayScaleX,
            height: vis.height / displayScaleY
        )
        let clipped = logical.intersection(CGRect(origin: .zero, size: ref))
        return clipped.isNull ? CGRect(origin: .zero, size: ref) : clipped
    }

    private func validateSelectedSignatureIndex() {
        guard let idx = selectedSignatureIndex else { return }
        if !document.items.indices.contains(idx) {
            selectedSignatureIndex = nil
            onSignatureSelectionChanged?(nil)
            return
        }
        if case .signature = document.items[idx] {
            return
        }
        selectedSignatureIndex = nil
        onSignatureSelectionChanged?(nil)
    }

    private func applyCurrentStyleToSelectedSignature() {
        guard activeTool == .signature,
              let idx = selectedSignatureIndex,
              document.items.indices.contains(idx),
              case var .signature(placed) = document.items[idx] else {
            return
        }
        guard placed.color != currentStyle.color || abs(placed.strokeWidth - currentStyle.strokeWidth) > 0.01 else {
            return
        }
        placed.color = currentStyle.color
        placed.strokeWidth = currentStyle.strokeWidth
        document.updateSignatureStyleCoalescing(at: idx, to: placed)
        onDocumentChanged?(document)
        onSignatureSelectionChanged?(placed)
        needsDisplay = true
    }

    private func setDrawingActive(_ active: Bool) {
        guard isActivelyDrawing != active else { return }
        isActivelyDrawing = active
        onDrawingStateChanged?(active)
    }

    public override func resetCursorRects() {
        guard let tool = activeTool else {
            super.resetCursorRects()
            return
        }
        if tool == .text {
            addCursorRect(bounds, cursor: .iBeam)
            return
        }
        if tool == .signature {
            addCursorRect(bounds, cursor: .arrow)
            if let placed = selectedPlacedSignature {
                let box = viewRect(forLogicalRect: placed.rect)
                addCursorRect(box, cursor: .openHand)
                for handle in SignatureCornerHandle.allCases {
                    let pt = viewPoint(forHandle: handle, inLogicalRect: placed.rect)
                    let handleHit = CGRect(x: pt.x - 8, y: pt.y - 8, width: 16, height: 16)
                    addCursorRect(handleHit, cursor: .crosshair)
                }
            }
            return
        }
        addCursorRect(bounds, cursor: .crosshair)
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

        if let placed = selectedPlacedSignature {
            drawSignatureSelectionOverlay(for: placed, in: ctx)
        }
    }

    private func drawSignatureSelectionOverlay(for placed: PlacedSignature, in ctx: CGContext) {
        let viewBox = viewRect(forLogicalRect: placed.rect)
        guard viewBox.width >= 2, viewBox.height >= 2 else { return }

        ctx.saveGState()
        let borderPath = CGPath(roundedRect: viewBox.insetBy(dx: -1.5, dy: -1.5), cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setStrokeColor(DarkroomTheme.nsAccentAmber.cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [5, 3])
        ctx.addPath(borderPath)
        ctx.strokePath()

        ctx.setLineDash(phase: 0, lengths: [])
        let handleSize: CGFloat = 9.0
        for handle in SignatureCornerHandle.allCases {
            let pt = viewPoint(forHandle: handle, inLogicalRect: placed.rect)
            let rect = CGRect(x: pt.x - handleSize * 0.5, y: pt.y - handleSize * 0.5, width: handleSize, height: handleSize)
            let hPath = CGPath(roundedRect: rect, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
            ctx.setFillColor(DarkroomTheme.nsTextPrimary.cgColor)
            ctx.addPath(hPath)
            ctx.fillPath()
            ctx.setStrokeColor(DarkroomTheme.nsAccentAmber.cgColor)
            ctx.setLineWidth(1.5)
            ctx.addPath(hPath)
            ctx.strokePath()
        }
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

        if tool == .signature {
            commitActiveTextIfNeeded()
            handleSignatureMouseDown(viewPoint: viewPoint, logicalPoint: point)
            return
        }

        commitActiveTextIfNeeded()
        dragStart = point
        currentPoints = [point]
        setDrawingActive(true)
        updateDraftItem(tool: tool, start: point, current: point, shiftPressed: event.modifierFlags.contains(.shift))
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let tool = activeTool, tool != .text else {
            super.mouseDragged(with: event)
            return
        }
        let current = toClampedLogicalPoint(convert(event.locationInWindow, from: nil))

        if tool == .signature {
            handleSignatureMouseDragged(logicalPoint: current)
            return
        }

        guard let start = dragStart else {
            super.mouseDragged(with: event)
            return
        }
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
        guard let tool = activeTool, tool != .text else {
            super.mouseUp(with: event)
            return
        }

        if tool == .signature {
            handleSignatureMouseUp()
            return
        }

        guard let start = dragStart else {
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

    private func handleSignatureMouseDown(viewPoint: CGPoint, logicalPoint: CGPoint) {
        // 1. Check corner resize handles on currently selected signature first
        if let idx = selectedSignatureIndex,
           document.items.indices.contains(idx),
           case let .signature(placed) = document.items[idx] {
            if let handle = hitTestSignatureHandle(atViewPoint: viewPoint, logicalRect: placed.rect) {
                let anchor = oppositeAnchor(for: handle, in: placed.rect)
                signatureDragSession = .resizing(
                    index: idx,
                    handle: handle,
                    anchor: anchor,
                    aspectRatio: placed.aspectRatio,
                    originalItem: .signature(placed)
                )
                setDrawingActive(true)
                return
            }
            if placed.rect.insetBy(dx: -4, dy: -4).contains(logicalPoint) {
                let offset = CGPoint(x: logicalPoint.x - placed.rect.origin.x, y: logicalPoint.y - placed.rect.origin.y)
                signatureDragSession = .moving(index: idx, offset: offset, originalItem: .signature(placed))
                setDrawingActive(true)
                return
            }
        }

        // 2. Hit-test any placed signature in reverse z-order
        for idx in document.items.indices.reversed() {
            if case let .signature(placed) = document.items[idx],
               placed.rect.insetBy(dx: -4, dy: -4).contains(logicalPoint) {
                selectedSignatureIndex = idx
                onSignatureSelectionChanged?(placed)
                let offset = CGPoint(x: logicalPoint.x - placed.rect.origin.x, y: logicalPoint.y - placed.rect.origin.y)
                signatureDragSession = .moving(index: idx, offset: offset, originalItem: .signature(placed))
                setDrawingActive(true)
                window?.invalidateCursorRects(for: self)
                needsDisplay = true
                return
            }
        }

        // 3. Clicked blank area -> deselect
        deselectSignature()
    }

    private func handleSignatureMouseDragged(logicalPoint: CGPoint) {
        guard let session = signatureDragSession else { return }
        let ref = effectiveReferenceSize

        switch session {
        case let .moving(index, offset, _):
            guard document.items.indices.contains(index),
                  case var .signature(placed) = document.items[index] else { return }
            let newX = min(max(0, logicalPoint.x - offset.x), max(0, ref.width - placed.rect.width))
            let newY = min(max(0, logicalPoint.y - offset.y), max(0, ref.height - placed.rect.height))
            placed.rect.origin = CGPoint(x: newX, y: newY)
            document.replaceInPlaceWithoutHistory(at: index, with: .signature(placed))
            needsDisplay = true

        case let .resizing(index, handle, anchor, aspectRatio, _):
            guard document.items.indices.contains(index),
                  case var .signature(placed) = document.items[index] else { return }
            placed.rect = Self.proportionalResizedSignatureRect(
                anchor: anchor,
                handle: handle,
                dragPoint: logicalPoint,
                aspectRatio: aspectRatio,
                canvasSize: ref
            )
            document.replaceInPlaceWithoutHistory(at: index, with: .signature(placed))
            needsDisplay = true
        }
    }

    private func handleSignatureMouseUp() {
        guard let session = signatureDragSession else { return }
        signatureDragSession = nil
        setDrawingActive(false)

        switch session {
        case let .moving(index, _, originalItem),
             let .resizing(index, _, _, _, originalItem):
            if document.items.indices.contains(index) {
                let finalItem = document.items[index]
                if finalItem != originalItem {
                    document.commitInPlaceChange(at: index, from: originalItem, to: finalItem)
                    onDocumentChanged?(document)
                }
                if case let .signature(placed) = finalItem {
                    onSignatureSelectionChanged?(placed)
                }
            }
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func viewRect(forLogicalRect logical: CGRect) -> CGRect {
        CGRect(
            x: logical.origin.x * displayScaleX,
            y: logical.origin.y * displayScaleY,
            width: logical.width * displayScaleX,
            height: logical.height * displayScaleY
        )
    }

    private func viewPoint(forHandle handle: SignatureCornerHandle, inLogicalRect rect: CGRect) -> CGPoint {
        let vr = viewRect(forLogicalRect: rect)
        switch handle {
        case .topLeft: return CGPoint(x: vr.minX, y: vr.minY)
        case .topRight: return CGPoint(x: vr.maxX, y: vr.minY)
        case .bottomLeft: return CGPoint(x: vr.minX, y: vr.maxY)
        case .bottomRight: return CGPoint(x: vr.maxX, y: vr.maxY)
        }
    }

    private func hitTestSignatureHandle(atViewPoint viewPoint: CGPoint, logicalRect: CGRect) -> SignatureCornerHandle? {
        let hitRadius: CGFloat = 11.0
        for handle in SignatureCornerHandle.allCases {
            let pt = self.viewPoint(forHandle: handle, inLogicalRect: logicalRect)
            if abs(viewPoint.x - pt.x) <= hitRadius && abs(viewPoint.y - pt.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    private func oppositeAnchor(for handle: SignatureCornerHandle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .topRight: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomLeft: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomRight: return CGPoint(x: rect.minX, y: rect.minY)
        }
    }

    private static func proportionalResizedSignatureRect(
        anchor: CGPoint,
        handle: SignatureCornerHandle,
        dragPoint: CGPoint,
        aspectRatio: CGFloat,
        canvasSize: CGSize
    ) -> CGRect {
        let safeAspect = min(max(aspectRatio, 0.35), 10.0)
        let dirX: CGFloat = (handle == .topRight || handle == .bottomRight) ? 1.0 : -1.0
        let dirY: CGFloat = (handle == .bottomLeft || handle == .bottomRight) ? 1.0 : -1.0

        let rawDx = max(0, (dragPoint.x - anchor.x) * dirX)
        let rawDy = max(0, (dragPoint.y - anchor.y) * dirY)

        let minH: CGFloat = 20.0
        let minW = max(24.0, minH * safeAspect)
        let maxAvailW = dirX > 0 ? max(minW, canvasSize.width - anchor.x) : max(minW, anchor.x)
        let maxAvailH = dirY > 0 ? max(minH, canvasSize.height - anchor.y) : max(minH, anchor.y)
        let maxW = max(minW, min(maxAvailW, maxAvailH * safeAspect))

        let targetW = max(rawDx, rawDy * safeAspect)
        let finalW = min(max(targetW, minW), maxW)
        let finalH = finalW / safeAspect

        let originX = dirX > 0 ? anchor.x : (anchor.x - finalW)
        let originY = dirY > 0 ? anchor.y : (anchor.y - finalH)
        return CGRect(x: originX, y: originY, width: finalW, height: finalH)
    }

    /// Programmatic resize helper for deterministic unit tests verifying proportional scaling math.
    internal func resizeSelectedSignatureForTesting(toBottomRight dragPoint: CGPoint) {
        guard let idx = selectedSignatureIndex,
              document.items.indices.contains(idx),
              case var .signature(placed) = document.items[idx] else {
            return
        }
        let original = AnnotationItem.signature(placed)
        placed.rect = Self.proportionalResizedSignatureRect(
            anchor: CGPoint(x: placed.rect.minX, y: placed.rect.minY),
            handle: .bottomRight,
            dragPoint: dragPoint,
            aspectRatio: placed.aspectRatio,
            canvasSize: effectiveReferenceSize
        )
        document.commitInPlaceChange(at: idx, from: original, to: .signature(placed))
        onDocumentChanged?(document)
        onSignatureSelectionChanged?(placed)
        needsDisplay = true
    }

    /// Programmatic move helper for deterministic unit tests verifying signature dragging & undo.
    internal func moveSelectedSignatureForTesting(to origin: CGPoint) {
        guard let idx = selectedSignatureIndex,
              document.items.indices.contains(idx),
              case var .signature(placed) = document.items[idx] else {
            return
        }
        let original = AnnotationItem.signature(placed)
        let ref = effectiveReferenceSize
        placed.rect.origin = CGPoint(
            x: min(max(0, origin.x), max(0, ref.width - placed.rect.width)),
            y: min(max(0, origin.y), max(0, ref.height - placed.rect.height))
        )
        document.commitInPlaceChange(at: idx, from: original, to: .signature(placed))
        onDocumentChanged?(document)
        onSignatureSelectionChanged?(placed)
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
        case .text, .signature:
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
        case let .signature(placed):
            return placed.rect.width >= 8 && placed.rect.height >= 8 && !placed.strokes.isEmpty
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
