import AppKit
import CoreGraphics
@preconcurrency import VisionKit

/// Reusable native text-selection overlay backed by Apple `VisionKit` (`ImageAnalysisOverlayView`)
/// with automatic fallback to `Vision` line selection (`FallbackTextSelectionView`).
///
/// Shared across:
/// - `PinnedImageWindowController` (floating pinned screenshots)
/// - `FreezeCaptureOverlayController` (post-selection screenshot overlay)
/// - `ScreenshotEditorWindowController` (image / scrolling screenshot editor)
@MainActor
internal final class LiveTextSelectionOverlayView: NSView {
    private weak var trackingImageView: NSImageView?
    internal let liveTextOverlay: ImageAnalysisOverlayView?
    internal let fallbackTextOverlay: FallbackTextSelectionView

    private var recognizedFullText: String = ""
    private var _hasRecognizedText: Bool = false

    /// Controls whether mouse text selection is currently active. Turning off clears selection.
    var isSelectionEnabled: Bool = true {
        didSet {
            guard oldValue != isSelectionEnabled else { return }
            if !isSelectionEnabled {
                clearSelection()
            }
            applyInteractionState()
        }
    }

    /// Optional extra predicate checked before VisionKit starts an interaction at a point in `self` bounds.
    var shouldAllowBeginAtLocalPoint: ((CGPoint) -> Bool)?

    /// Optional hook to append host-specific context menu items to VisionKit's native menu.
    var onAugmentContextMenu: ((NSMenu) -> Void)?

    /// Fired when the user explicitly clicks a menu copy action on the fallback overlay.
    var onCopyFallbackText: ((String, Bool) -> Void)?

    var hasRecognizedText: Bool {
        _hasRecognizedText
    }

    var hasActiveSelection: Bool {
        if let liveTextOverlay, liveTextOverlay.hasActiveTextSelection {
            return true
        }
        return fallbackTextOverlay.hasActiveSelection
    }

    var selectedText: String? {
        if let liveTextOverlay, liveTextOverlay.hasActiveTextSelection {
            let selected = liveTextOverlay.selectedText
            if !selected.isEmpty {
                return selected
            }
        }
        if fallbackTextOverlay.hasActiveSelection {
            let selected = fallbackTextOverlay.selectedText
            if !selected.isEmpty {
                return selected
            }
        }
        return nil
    }

    var allText: String? {
        if let liveTextOverlay {
            let text = liveTextOverlay.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                return text
            }
        }
        return recognizedFullText.isEmpty ? nil : recognizedFullText
    }

    init(
        frame frameRect: NSRect,
        trackingImageView: NSImageView? = nil,
        preferLiveTextOverlay: Bool = ImageAnalyzer.isSupported
    ) {
        self.trackingImageView = trackingImageView

        let fallback = FallbackTextSelectionView(frame: CGRect(origin: .zero, size: frameRect.size))
        fallback.isHidden = true
        self.fallbackTextOverlay = fallback

        if preferLiveTextOverlay {
            let overlay = ImageAnalysisOverlayView(frame: CGRect(origin: .zero, size: frameRect.size))
            if let trackingImageView {
                overlay.trackingImageView = trackingImageView
            }
            overlay.preferredInteractionTypes = [.textSelection]
            overlay.isSupplementaryInterfaceHidden = true
            self.liveTextOverlay = overlay
        } else {
            self.liveTextOverlay = nil
        }

        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        if let liveTextOverlay {
            liveTextOverlay.delegate = self
            addSubview(liveTextOverlay)
        }
        addSubview(fallbackTextOverlay)
        syncGeometry()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyOCRResult(_ result: PinnedImageOCRResult) {
        recognizedFullText = result.fullText
        _hasRecognizedText = result.hasText

        if let analysis = result.visionKitAnalysis, let liveTextOverlay {
            liveTextOverlay.analysis = analysis
            fallbackTextOverlay.lines = []
        } else {
            liveTextOverlay?.analysis = nil
            fallbackTextOverlay.lines = result.fallbackLines
        }
        applyInteractionState()
        syncGeometry()
    }

    func clearOCRResult() {
        recognizedFullText = ""
        _hasRecognizedText = false
        clearSelection()
        liveTextOverlay?.analysis = nil
        fallbackTextOverlay.lines = []
        applyInteractionState()
    }

    @discardableResult
    func selectAllText() -> Bool {
        guard isSelectionEnabled, _hasRecognizedText else { return false }
        if let liveTextOverlay, liveTextOverlay.analysis != nil {
            let full = liveTextOverlay.text
            guard !full.isEmpty else { return false }
            liveTextOverlay.selectedRanges = [full.startIndex..<full.endIndex]
            return true
        }
        if !fallbackTextOverlay.lines.isEmpty {
            fallbackTextOverlay.selectAll()
            return true
        }
        return false
    }

    func clearSelection() {
        liveTextOverlay?.resetSelection()
        fallbackTextOverlay.resetSelection()
    }

    func syncGeometry() {
        if let liveTextOverlay {
            liveTextOverlay.frame = bounds
            liveTextOverlay.setContentsRectNeedsUpdate()
        }
        fallbackTextOverlay.frame = bounds
    }

    override func layout() {
        super.layout()
        syncGeometry()
    }

    /// Converts a point in `self` (non-flipped AppKit bottom-left coordinates) into the coordinate space
    /// expected by VisionKit's `hasText(at:)` / `hasInteractiveItem(at:)`.
    /// On macOS, `ImageAnalysisOverlayView` reports `isFlipped == false` while hosting a flipped
    /// `VKCImageAnalysisOverlayView` subview whose top-left origin coordinate space these APIs use directly.
    private func visionKitQueryPoint(fromLocalPoint localPoint: CGPoint, in overlay: ImageAnalysisOverlayView) -> CGPoint {
        if let internalView = overlay.subviews.first, internalView.isFlipped != self.isFlipped {
            return internalView.convert(localPoint, from: self)
        }
        return overlay.convert(localPoint, from: self)
    }

    /// Converts a point received from `ImageAnalysisOverlayViewDelegate.overlayView(_:shouldBeginAt:...)`
    /// back into `self` (non-flipped AppKit bottom-left coordinates).
    private func localPoint(fromVisionKitPoint point: CGPoint, in overlay: ImageAnalysisOverlayView) -> CGPoint {
        if let internalView = overlay.subviews.first, internalView.isFlipped != self.isFlipped {
            return convert(point, from: internalView)
        }
        return convert(point, from: overlay)
    }

    /// Returns whether `localPoint` (in `self.bounds`) hits recognized selectable text while selection is enabled.
    func hasText(at localPoint: CGPoint, modifierFlags: NSEvent.ModifierFlags = NSEvent.modifierFlags) -> Bool {
        guard isSelectionEnabled,
              _hasRecognizedText,
              !isHidden,
              !modifierFlags.contains(.option),
              bounds.contains(localPoint) else {
            return false
        }
        if let allow = shouldAllowBeginAtLocalPoint, !allow(localPoint) {
            return false
        }
        if let liveTextOverlay, liveTextOverlay.analysis != nil {
            let queryPoint = visionKitQueryPoint(fromLocalPoint: localPoint, in: liveTextOverlay)
            return liveTextOverlay.hasText(at: queryPoint) || liveTextOverlay.hasInteractiveItem(at: queryPoint)
        }
        if !fallbackTextOverlay.isHidden {
            let fallbackPoint = fallbackTextOverlay.convert(localPoint, from: self)
            return fallbackTextOverlay.hasText(at: fallbackPoint)
        }
        return false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        guard hasText(at: localPoint) else {
            return nil
        }
        if let liveTextOverlay, liveTextOverlay.analysis != nil {
            return liveTextOverlay.hitTest(localPoint) ?? liveTextOverlay
        }
        if !fallbackTextOverlay.isHidden {
            return fallbackTextOverlay
        }
        return nil
    }

    // Absorb mouse events that VisionKit bubbles up the responder chain after hitTest routed
    // a text hit into this overlay, so text-selection drags never leak into parent move/drag handlers.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    func cleanup() {
        liveTextOverlay?.delegate = nil
        liveTextOverlay?.analysis = nil
        fallbackTextOverlay.lines = []
    }

    private func applyInteractionState() {
        let canUseLive = isSelectionEnabled && _hasRecognizedText && (liveTextOverlay?.analysis != nil)
        liveTextOverlay?.preferredInteractionTypes = canUseLive ? [.textSelection] : []
        if canUseLive {
            liveTextOverlay?.setContentsRectNeedsUpdate()
        }
        let canUseFallback = isSelectionEnabled && _hasRecognizedText && (liveTextOverlay?.analysis == nil) && !fallbackTextOverlay.lines.isEmpty
        fallbackTextOverlay.isHidden = !canUseFallback
    }
}

// MARK: - VisionKit ImageAnalysisOverlayViewDelegate

extension LiveTextSelectionOverlayView: ImageAnalysisOverlayViewDelegate {
    func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
        CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    func contentView(for overlayView: ImageAnalysisOverlayView) -> NSView? {
        trackingImageView ?? self
    }

    func overlayView(
        _ overlayView: ImageAnalysisOverlayView,
        shouldBeginAt point: CGPoint,
        forAnalysisType analysisType: ImageAnalysisOverlayView.InteractionTypes
    ) -> Bool {
        guard isSelectionEnabled,
              _hasRecognizedText,
              !NSEvent.modifierFlags.contains(.option) else {
            return false
        }
        let localPt = localPoint(fromVisionKitPoint: point, in: overlayView)
        if let allow = shouldAllowBeginAtLocalPoint, !allow(localPt) {
            return false
        }
        return true
    }

    func overlayView(
        _ overlayView: ImageAnalysisOverlayView,
        shouldHandleKeyDownEvent event: NSEvent
    ) -> Bool {
        if event.keyCode == 53 {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command || flags == [.command, .shift] {
            return false
        }
        return true
    }

    func overlayView(
        _ overlayView: ImageAnalysisOverlayView,
        updatedMenuFor menu: NSMenu,
        for event: NSEvent,
        at point: CGPoint
    ) -> NSMenu {
        onAugmentContextMenu?(menu)
        return menu
    }
}

// MARK: - Vision Fallback Text Selection Overlay (non-Live-Text Macs & deterministic tests)

@MainActor
internal final class FallbackTextSelectionView: NSView {
    var lines: [RecognizedTextLine] = [] {
        didSet {
            selectedIndices.removeAll()
            rebuildHighlightLayers()
        }
    }

    private(set) var selectedIndices: Set<Int> = []
    private var highlightLayers: [CALayer] = []
    private var dragStartPoint: CGPoint?
    private var dragSelectionRect: CGRect?

    var hasActiveSelection: Bool {
        !selectedIndices.isEmpty
    }

    var selectedText: String {
        let picked = selectedIndices.sorted().compactMap { idx -> RecognizedTextLine? in
            guard lines.indices.contains(idx) else { return nil }
            return lines[idx]
        }
        return ImageOCRService.joinLines(picked)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func rect(for line: RecognizedTextLine) -> CGRect {
        let box = line.normalizedBoundingBox
        return CGRect(
            x: box.minX * bounds.width,
            y: box.minY * bounds.height,
            width: box.width * bounds.width,
            height: box.height * bounds.height
        )
    }

    func hasText(at localPoint: CGPoint) -> Bool {
        lineIndex(at: localPoint) != nil
    }

    func lineIndex(at localPoint: CGPoint) -> Int? {
        for (idx, line) in lines.enumerated() {
            if rect(for: line).insetBy(dx: -3, dy: -2).contains(localPoint) {
                return idx
            }
        }
        return nil
    }

    func selectAll() {
        selectedIndices = Set(lines.indices)
        rebuildHighlightLayers()
    }

    func resetSelection() {
        guard !selectedIndices.isEmpty || dragSelectionRect != nil else { return }
        selectedIndices.removeAll()
        dragSelectionRect = nil
        rebuildHighlightLayers()
    }

    override func layout() {
        super.layout()
        rebuildHighlightLayers()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        dragStartPoint = pt
        if let hit = lineIndex(at: pt) {
            selectedIndices = [hit]
        } else {
            selectedIndices.removeAll()
        }
        dragSelectionRect = nil
        rebuildHighlightLayers()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStartPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        let selectionRect = CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
        dragSelectionRect = selectionRect
        var hits: Set<Int> = []
        for (idx, line) in lines.enumerated() {
            if rect(for: line).intersects(selectionRect) {
                hits.insert(idx)
            }
        }
        selectedIndices = hits
        rebuildHighlightLayers()
    }

    override func mouseUp(with event: NSEvent) {
        dragStartPoint = nil
        dragSelectionRect = nil
        rebuildHighlightLayers()
    }

    private func rebuildHighlightLayers() {
        for layer in highlightLayers {
            layer.removeFromSuperlayer()
        }
        highlightLayers.removeAll()
        guard let rootLayer = self.layer, !selectedIndices.isEmpty else { return }

        let fillColor = DarkroomTheme.nsAccentAmber.withAlphaComponent(0.28).cgColor
        let strokeColor = DarkroomTheme.nsAccentAmber.withAlphaComponent(0.78).cgColor

        for idx in selectedIndices.sorted() where lines.indices.contains(idx) {
            let box = CALayer()
            box.frame = rect(for: lines[idx]).insetBy(dx: -2, dy: -1)
            box.backgroundColor = fillColor
            box.borderColor = strokeColor
            box.borderWidth = 1.0
            box.cornerRadius = 3.5
            box.cornerCurve = .continuous
            rootLayer.addSublayer(box)
            highlightLayers.append(box)
        }
    }
}
