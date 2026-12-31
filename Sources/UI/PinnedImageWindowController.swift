import AppKit
import CoreGraphics
import Observation
import SwiftUI
@preconcurrency import VisionKit

/// Pure geometry helpers for aspect-preserving pinned window scaling.
public enum PinnedImageGeometry {
    public static func clampedScale(
        currentScale: CGFloat,
        factor: CGFloat,
        logicalSize: CGSize,
        minScale: CGFloat = 0.25,
        maxScale: CGFloat = 3.0
    ) -> CGFloat {
        let minWidthScale = logicalSize.width > 0 ? min(1.0, 60.0 / logicalSize.width) : minScale
        let minHeightScale = logicalSize.height > 0 ? min(1.0, 40.0 / logicalSize.height) : minScale
        let effectiveMinScale = max(minScale, minWidthScale, minHeightScale)
        let candidate = currentScale * factor
        return min(max(effectiveMinScale, candidate), maxScale)
    }

    public static func scaledFrame(
        around currentFrame: CGRect,
        logicalSize: CGSize,
        scale: CGFloat
    ) -> CGRect {
        let rawW = max(1.0, logicalSize.width * scale)
        let rawH = max(1.0, logicalSize.height * scale)
        let newSize = CGSize(
            width: max(1.0, (rawW * 2.0).rounded() / 2.0),
            height: max(1.0, (rawH * 2.0).rounded() / 2.0)
        )
        let newOrigin = CGPoint(
            x: currentFrame.midX - newSize.width / 2.0,
            y: currentFrame.midY - newSize.height / 2.0
        )
        return CGRect(origin: newOrigin, size: newSize)
    }
}

@MainActor
public final class PinnedImageWindowController {
    private var panels: [ObjectIdentifier: PinPanelEntry] = [:]

    private final class PinPanelEntry {
        let panel: PinnedFloatingPanel
        let contentView: PinnedImageContentView
        let image: CGImage
        let logicalSize: CGSize
        var scale: CGFloat = 1.0
        var ocrTask: Task<Void, Never>?

        init(
            panel: PinnedFloatingPanel,
            contentView: PinnedImageContentView,
            image: CGImage,
            logicalSize: CGSize
        ) {
            self.panel = panel
            self.contentView = contentView
            self.image = image
            self.logicalSize = logicalSize
        }
    }

    public init() {}

    /// Pins an image to the desktop as a freely movable, zoomable floating window with automatic
    /// offline Live Text OCR for direct mouse text selection and copying.
    @discardableResult
    public func pin(
        image: CGImage,
        atAppKitRect rect: CGRect,
        onEdit: @escaping (CGImage) -> Void,
        onSave: @escaping (CGImage) -> Void,
        onCopy: @escaping (CGImage) -> Void,
        onCopyText: ((String, Bool) -> Void)? = nil
    ) -> NSPanel {
        pinInternal(
            image: image,
            atAppKitRect: rect,
            preferLiveTextOverlay: ImageAnalyzer.isSupported,
            runAutomaticOCR: true,
            onEdit: onEdit,
            onSave: onSave,
            onCopy: onCopy,
            onCopyText: onCopyText
        )
    }

    @discardableResult
    internal func pinForTesting(
        image: CGImage,
        atAppKitRect rect: CGRect,
        preferLiveTextOverlay: Bool = ImageAnalyzer.isSupported,
        runAutomaticOCR: Bool = false,
        onEdit: @escaping (CGImage) -> Void = { _ in },
        onSave: @escaping (CGImage) -> Void = { _ in },
        onCopy: @escaping (CGImage) -> Void = { _ in },
        onCopyText: ((String, Bool) -> Void)? = nil
    ) -> PinnedFloatingPanel {
        pinInternal(
            image: image,
            atAppKitRect: rect,
            preferLiveTextOverlay: preferLiveTextOverlay,
            runAutomaticOCR: runAutomaticOCR,
            onEdit: onEdit,
            onSave: onSave,
            onCopy: onCopy,
            onCopyText: onCopyText
        )
    }

    public var pinnedCount: Int {
        panels.count
    }

    public func closeAll() {
        let keys = Array(panels.keys)
        for key in keys {
            close(key: key)
        }
    }

    private func pinInternal(
        image: CGImage,
        atAppKitRect rect: CGRect,
        preferLiveTextOverlay: Bool,
        runAutomaticOCR: Bool,
        onEdit: @escaping (CGImage) -> Void,
        onSave: @escaping (CGImage) -> Void,
        onCopy: @escaping (CGImage) -> Void,
        onCopyText: ((String, Bool) -> Void)?
    ) -> PinnedFloatingPanel {
        let safeSize = CGSize(width: max(20, rect.width), height: max(20, rect.height))
        let initialFrame = CGRect(origin: rect.origin, size: safeSize)

        let panel = PinnedFloatingPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true

        let key = ObjectIdentifier(panel)
        let contentView = PinnedImageContentView(
            frame: CGRect(origin: .zero, size: safeSize),
            image: image,
            logicalSize: safeSize,
            preferLiveTextOverlay: preferLiveTextOverlay
        )

        let entry = PinPanelEntry(
            panel: panel,
            contentView: contentView,
            image: image,
            logicalSize: safeSize
        )

        let copyTextHandler: (String, Bool) -> Void = { text, isAll in
            ClipboardService.copyText(text)
            onCopyText?(text, isAll)
        }

        contentView.onCopyImageAndClose = { [weak self] in
            onCopy(image)
            self?.close(key: key)
        }
        contentView.onCopyImageOnly = {
            onCopy(image)
        }
        contentView.onCopyText = { text, isAll in
            copyTextHandler(text, isAll)
        }
        contentView.onEdit = { [weak self] in
            self?.close(key: key)
            onEdit(image)
        }
        contentView.onSave = {
            onSave(image)
        }
        contentView.onClose = { [weak self] in
            self?.close(key: key)
        }
        contentView.onResetZoom = { [weak self] in
            self?.setScale(key: key, targetScale: 1.0)
        }

        panel.contentView = contentView
        panel.onScrollZoom = { [weak self] deltaY in
            let factor: CGFloat = deltaY > 0 ? 1.08 : 0.92
            self?.scale(key: key, factor: factor)
        }
        panel.onMagnifyZoom = { [weak self] magnification in
            let factor = max(0.5, min(1.5, 1.0 + magnification))
            self?.scale(key: key, factor: factor)
        }
        panel.onStepZoom = { [weak self] factor in
            self?.scale(key: key, factor: factor)
        }
        panel.onResetZoom = { [weak self] in
            self?.setScale(key: key, targetScale: 1.0)
        }
        panel.onSmartCopy = { [weak contentView] in
            guard let contentView else { return false }
            if let selected = contentView.selectedRecognizedText(), !selected.isEmpty {
                copyTextHandler(selected, false)
                return true
            }
            onCopy(image)
            return true
        }
        panel.onCopyAllText = { [weak contentView] in
            guard let contentView, let all = contentView.allRecognizedText(), !all.isEmpty else {
                return false
            }
            copyTextHandler(all, true)
            return true
        }
        panel.onSelectAllText = { [weak contentView] in
            contentView?.selectAllRecognizedText() ?? false
        }
        panel.onEscape = { [weak self, weak contentView] in
            if let contentView, contentView.hasActiveTextSelection {
                contentView.clearTextSelection()
                return
            }
            self?.close(key: key)
        }
        panel.onClose = { [weak self] in
            self?.close(key: key)
        }
        panel.onFlagsChanged = { [weak contentView] in
            contentView?.refreshCursorForCurrentMouse()
        }

        panel.orderFrontRegardless()
        panel.invalidateShadow()
        panels[key] = entry

        if runAutomaticOCR {
            entry.ocrTask = Task { @MainActor [weak self, weak contentView] in
                let result = await ImageOCRService.analyze(image: image)
                guard !Task.isCancelled, self?.panels[key] != nil, let contentView else { return }
                contentView.applyOCRResult(result)
            }
        }

        return panel
    }

    internal func scale(key: ObjectIdentifier, factor: CGFloat) {
        guard let entry = panels[key] else { return }
        let nextScale = PinnedImageGeometry.clampedScale(
            currentScale: entry.scale,
            factor: factor,
            logicalSize: entry.logicalSize
        )
        applyScale(entry: entry, newScale: nextScale)
    }

    internal func setScale(key: ObjectIdentifier, targetScale: CGFloat) {
        guard let entry = panels[key] else { return }
        let nextScale = PinnedImageGeometry.clampedScale(
            currentScale: 1.0,
            factor: targetScale,
            logicalSize: entry.logicalSize
        )
        applyScale(entry: entry, newScale: nextScale)
    }

    private func applyScale(entry: PinPanelEntry, newScale: CGFloat) {
        entry.scale = newScale
        let newFrame = PinnedImageGeometry.scaledFrame(
            around: entry.panel.frame,
            logicalSize: entry.logicalSize,
            scale: newScale
        )
        entry.panel.setFrame(newFrame, display: true)
        entry.panel.invalidateShadow()
        entry.contentView.notifyScaleChanged(newScale)
    }

    internal func close(key: ObjectIdentifier) {
        guard let entry = panels.removeValue(forKey: key) else { return }
        entry.ocrTask?.cancel()
        entry.ocrTask = nil
        entry.contentView.cleanup()
        entry.panel.orderOut(nil)
        entry.panel.close()
    }
}

// MARK: - Borderless Freely-Movable Floating Panel

internal final class PinnedFloatingPanel: NSPanel {
    var onScrollZoom: ((CGFloat) -> Void)?
    var onMagnifyZoom: ((CGFloat) -> Void)?
    var onStepZoom: ((CGFloat) -> Void)?
    var onResetZoom: (() -> Void)?
    var onSmartCopy: (() -> Bool)?
    var onCopyAllText: (() -> Bool)?
    var onSelectAllText: (() -> Bool)?
    var onEscape: (() -> Void)?
    var onClose: (() -> Void)?
    var onFlagsChanged: (() -> Void)?

    internal var pinnedContentViewForTesting: PinnedImageContentView? {
        contentView as? PinnedImageContentView
    }

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Allow completely unrestricted dragging across displays, negative coordinates, and screen edges.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            orderFront(nil)
            if !isKeyWindow {
                makeKey()
            }
        case .scrollWheel:
            if abs(event.scrollingDeltaY) > 0.2 && abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) {
                onScrollZoom?(event.scrollingDeltaY)
                return
            }
        case .magnify:
            if abs(event.magnification) > 0.001 {
                onMagnifyZoom?(event.magnification)
                return
            }
        case .flagsChanged:
            onFlagsChanged?()
        default:
            break
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        if handleShortcutEvent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if handleShortcutEvent(event) {
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    @discardableResult
    internal func handleShortcutEvent(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 { // Esc
            onEscape?()
            return true
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased()

        if flags == .command {
            switch chars {
            case "c":
                return onSmartCopy?() ?? false
            case "a":
                return onSelectAllText?() ?? false
            case "w":
                onClose?()
                return true
            case "=", "+":
                onStepZoom?(1.12)
                return true
            case "-":
                onStepZoom?(1.0 / 1.12)
                return true
            case "0":
                onResetZoom?()
                return true
            default:
                break
            }
        } else if flags == [.command, .shift], chars == "c" {
            return onCopyAllText?() ?? false
        }
        return false
    }
}

// MARK: - Native AppKit Content View (Image + Live Text Overlay + Free Drag + Hover Toolbar)

@MainActor
internal final class PinnedImageContentView: NSView {
    private static let cornerRadius: CGFloat = 6.0
    private static let toolbarInset: CGFloat = 6.0
    private static let compactWidthThreshold: CGFloat = 224.0
    private static let dragThreshold: CGFloat = 2.0
    private static let gripHandleWidth: CGFloat = 22.0

    let image: CGImage
    let logicalSize: CGSize

    var onCopyImageAndClose: (() -> Void)?
    var onCopyImageOnly: (() -> Void)?
    var onCopyText: ((String, Bool) -> Void)?
    var onEdit: (() -> Void)?
    var onSave: (() -> Void)?
    var onClose: (() -> Void)?
    var onResetZoom: (() -> Void)?

    private let imageView: NSImageView
    private let textOverlay: LiveTextSelectionOverlayView
    private let borderView: ContinuousBorderOverlayView
    private let zoomBadgeView: ZoomBadgePillView
    private let toolbarModel = PinnedHoverToolbarModel()
    private let toolbarHost: NSHostingView<PinnedHoverToolbarView>

    private var trackingArea: NSTrackingArea?
    private var zoomBadgeFadeTask: Task<Void, Never>?

    private var isHovered: Bool = false {
        didSet {
            guard oldValue != isHovered else { return }
            updateHoverPresentation()
        }
    }

    // Active window drag state
    private var isPointerTrackingDrag = false
    private var isDraggingWindow = false
    private var dragStartedOnHandle = false
    private var dragStartScreenPoint: CGPoint = .zero
    private var dragStartWindowOrigin: CGPoint = .zero
    private var pushedClosedHandCursor = false

    // MARK: Testing Hooks
    internal var isOCREnabled: Bool { toolbarModel.isOCREnabled }
    internal var hasRecognizedText: Bool { toolbarModel.hasRecognizedText }
    internal var liveTextOverlayForTesting: ImageAnalysisOverlayView? { textOverlay.liveTextOverlay }
    internal var fallbackTextOverlayForTesting: FallbackTextSelectionView { textOverlay.fallbackTextOverlay }
    internal var toolbarHostForTesting: NSView { toolbarHost }
    internal var isToolbarVisibleForTesting: Bool { !toolbarHost.isHidden && toolbarHost.alphaValue > 0.01 }
    internal var toolbarModelForTesting: PinnedHoverToolbarModel { toolbarModel }

    internal func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
        textOverlay.contentsRect(for: overlayView)
    }

    init(
        frame frameRect: NSRect,
        image: CGImage,
        logicalSize: CGSize,
        preferLiveTextOverlay: Bool
    ) {
        self.image = image
        self.logicalSize = logicalSize

        let imgView = NSImageView(frame: CGRect(origin: .zero, size: frameRect.size))
        imgView.image = NSImage(cgImage: image, size: logicalSize)
        imgView.imageScaling = .scaleAxesIndependently
        imgView.imageAlignment = .alignCenter
        imgView.isEditable = false
        imgView.animates = false
        imgView.unregisterDraggedTypes()
        self.imageView = imgView

        self.textOverlay = LiveTextSelectionOverlayView(
            frame: CGRect(origin: .zero, size: frameRect.size),
            trackingImageView: imgView,
            preferLiveTextOverlay: preferLiveTextOverlay
        )

        self.borderView = ContinuousBorderOverlayView(
            frame: CGRect(origin: .zero, size: frameRect.size),
            cornerRadius: Self.cornerRadius
        )
        self.zoomBadgeView = ZoomBadgePillView(frame: .zero)
        self.toolbarHost = NSHostingView(rootView: PinnedHoverToolbarView(model: toolbarModel))
        self.toolbarHost.sizingOptions = [.intrinsicContentSize]
        self.toolbarHost.isHidden = true
        self.toolbarHost.alphaValue = 0

        super.init(frame: frameRect)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = Self.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        textOverlay.shouldAllowBeginAtLocalPoint = { [weak self] localPoint in
            guard let self, !self.isDraggingWindow else { return false }
            if self.isToolbarInteractive && self.toolbarHost.frame.contains(localPoint) {
                return false
            }
            return true
        }
        textOverlay.onAugmentContextMenu = { [weak self] menu in
            guard let self else { return }
            if !menu.items.isEmpty {
                menu.addItem(.separator())
            }
            self.appendPinnedActionMenuItems(to: menu, includeTextSelectionCopy: false)
        }

        addSubview(imageView)
        addSubview(textOverlay)
        addSubview(borderView)
        addSubview(zoomBadgeView)
        addSubview(toolbarHost)

        wireToolbarCallbacks()
        layoutSubviewsManually()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    private func wireToolbarCallbacks() {
        toolbarModel.onToggleOCR = { [weak self] in
            self?.toggleOCRMode()
        }
        toolbarModel.onCopyAllText = { [weak self] in
            self?.copyAllRecognizedText()
        }
        toolbarModel.onEdit = { [weak self] in
            self?.onEdit?()
        }
        toolbarModel.onSave = { [weak self] in
            self?.onSave?()
        }
        toolbarModel.onCopyImageAndClose = { [weak self] in
            self?.onCopyImageAndClose?()
        }
        toolbarModel.onClose = { [weak self] in
            self?.onClose?()
        }
    }

    func cleanup() {
        zoomBadgeFadeTask?.cancel()
        zoomBadgeFadeTask = nil
        DarkroomTooltipController.shared.hideImmediately()
        popClosedHandIfNeeded()
        textOverlay.cleanup()
    }

    // MARK: - OCR State & Actions

    func applyOCRResult(_ result: PinnedImageOCRResult) {
        toolbarModel.isAnalyzingOCR = false
        toolbarModel.hasRecognizedText = result.hasText
        textOverlay.isSelectionEnabled = toolbarModel.isOCREnabled
        textOverlay.applyOCRResult(result)
        layoutToolbar()
    }

    func toggleOCRMode() {
        setOCREnabled(!toolbarModel.isOCREnabled)
    }

    func setOCREnabled(_ enabled: Bool) {
        guard toolbarModel.isOCREnabled != enabled else { return }
        toolbarModel.isOCREnabled = enabled
        textOverlay.isSelectionEnabled = enabled
        refreshCursorForCurrentMouse()
    }

    var hasActiveTextSelection: Bool {
        textOverlay.hasActiveSelection
    }

    func selectedRecognizedText() -> String? {
        textOverlay.selectedText
    }

    func allRecognizedText() -> String? {
        textOverlay.allText
    }

    func copyAllRecognizedText() {
        guard let text = allRecognizedText(), !text.isEmpty else { return }
        onCopyText?(text, true)
    }

    @discardableResult
    func selectAllRecognizedText() -> Bool {
        textOverlay.selectAllText()
    }

    func clearTextSelection() {
        textOverlay.clearSelection()
    }

    // MARK: - Layout & Tracking

    override func layout() {
        super.layout()
        layoutSubviewsManually()
    }

    private func layoutSubviewsManually() {
        imageView.frame = bounds
        textOverlay.frame = bounds
        textOverlay.syncGeometry()
        borderView.frame = bounds
        layoutToolbar()
        layoutZoomBadge()
    }

    private func layoutToolbar() {
        let shouldBeCompact = bounds.width < Self.compactWidthThreshold
        if toolbarModel.isCompactWidth != shouldBeCompact {
            toolbarModel.isCompactWidth = shouldBeCompact
        }
        toolbarHost.invalidateIntrinsicContentSize()
        let rawFit = toolbarHost.fittingSize
        let width = min(max(1, ceil(rawFit.width)), max(1, bounds.width - Self.toolbarInset * 2))
        let height = max(1, ceil(rawFit.height))
        let targetFrame = CGRect(
            x: max(Self.toolbarInset, bounds.maxX - width - Self.toolbarInset),
            y: max(Self.toolbarInset, bounds.maxY - height - Self.toolbarInset),
            width: width,
            height: height
        )
        if abs(toolbarHost.frame.origin.x - targetFrame.origin.x) > 0.5
            || abs(toolbarHost.frame.origin.y - targetFrame.origin.y) > 0.5
            || abs(toolbarHost.frame.width - targetFrame.width) > 0.5
            || abs(toolbarHost.frame.height - targetFrame.height) > 0.5 {
            toolbarHost.frame = targetFrame
        }
    }

    private func layoutZoomBadge() {
        guard !zoomBadgeView.isHidden else { return }
        let fit = zoomBadgeView.intrinsicContentSize
        zoomBadgeView.frame = CGRect(
            x: 8,
            y: 8,
            width: fit.width,
            height: fit.height
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func notifyScaleChanged(_ scale: CGFloat) {
        let percent = Int((scale * 100.0).rounded())
        toolbarModel.scalePercent = percent
        layoutSubviewsManually()

        zoomBadgeFadeTask?.cancel()
        zoomBadgeView.text = "\(percent)%"
        zoomBadgeView.isHidden = false
        layoutZoomBadge()
        zoomBadgeView.alphaValue = 1.0

        zoomBadgeFadeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self else { return }
            let badge = self.zoomBadgeView
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                badge.animator().alphaValue = 0.0
            }, completionHandler: {
                Task { @MainActor in
                    guard badge.alphaValue <= 0.01 else { return }
                    badge.isHidden = true
                }
            })
        }
    }

    private func updateHoverPresentation() {
        borderView.isHighlighted = isHovered
        if isHovered {
            layoutToolbar()
            toolbarHost.isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                toolbarHost.animator().alphaValue = 1.0
            }
        } else {
            DarkroomTooltipController.shared.hideImmediately()
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.12
                toolbarHost.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, !self.isHovered else { return }
                    self.toolbarHost.isHidden = true
                }
            })
        }
    }

    internal func setHoveredForTesting(_ hovered: Bool) {
        isHovered = hovered
        toolbarHost.isHidden = !hovered
        toolbarHost.alphaValue = hovered ? 1.0 : 0.0
        if hovered {
            layoutToolbar()
        }
    }

    // MARK: - Smart Event Routing (Text Selection vs Free Drag)

    private var isToolbarInteractive: Bool {
        !toolbarHost.isHidden && toolbarHost.alphaValue > 0.01
    }

    internal func isPointInToolbarDragHandle(_ localPoint: CGPoint) -> Bool {
        guard isToolbarInteractive, !toolbarModel.isCompactWidth else { return false }
        let handleRect = CGRect(
            x: toolbarHost.frame.minX,
            y: toolbarHost.frame.minY,
            width: min(Self.gripHandleWidth, toolbarHost.frame.width),
            height: toolbarHost.frame.height
        )
        return handleRect.contains(localPoint)
    }

    internal func shouldRouteToTextOverlay(at localPoint: CGPoint, modifierFlags: NSEvent.ModifierFlags = NSEvent.modifierFlags) -> Bool {
        guard !isDraggingWindow else { return false }
        let overlayPoint = textOverlay.convert(localPoint, from: self)
        return textOverlay.hasText(at: overlayPoint, modifierFlags: modifierFlags)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        guard bounds.contains(localPoint) else { return nil }

        // 1. Floating hover toolbar (leading drag grip routes to self; buttons route to toolbarHost)
        if isToolbarInteractive && toolbarHost.frame.contains(localPoint) {
            if isPointInToolbarDragHandle(localPoint) {
                return self
            }
            return toolbarHost.hitTest(localPoint) ?? toolbarHost
        }

        // 2. Recognized text hits route to Live Text / fallback text selection overlay
        if shouldRouteToTextOverlay(at: localPoint), let textHit = textOverlay.hitTest(localPoint) {
            return textHit
        }

        // 3. All non-text areas (or OCR-off / Option-held) route to self for smooth dragging & blank double-click
        return self
    }

    // MARK: - Mouse Hover, Cursor & Free Window Dragging

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        updateCursor(forLocalPoint: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if !isDraggingWindow {
            isHovered = false
            NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if !isHovered {
            isHovered = true
        }
        updateCursor(forLocalPoint: convert(event.locationInWindow, from: nil))
    }

    func refreshCursorForCurrentMouse() {
        guard let window else { return }
        let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(localPoint) else { return }
        updateCursor(forLocalPoint: localPoint)
    }

    private func updateCursor(forLocalPoint localPoint: CGPoint) {
        guard !isDraggingWindow else { return }
        if isPointInToolbarDragHandle(localPoint) {
            NSCursor.openHand.set()
            return
        }
        if isToolbarInteractive && toolbarHost.frame.contains(localPoint) {
            NSCursor.arrow.set()
            return
        }
        if NSEvent.modifierFlags.contains(.option) {
            NSCursor.openHand.set()
            return
        }
        if shouldRouteToTextOverlay(at: localPoint) {
            if textOverlay.liveTextOverlay?.analysis == nil {
                NSCursor.iBeam.set()
            }
            return
        }
        NSCursor.arrow.set()
    }

    private func dragScreenPoint(for event: NSEvent, in window: NSWindow) -> CGPoint {
        if let cgEvent = event.cgEvent {
            let cgPoint = cgEvent.location
            let primaryHeight = CoordinateConverter.primaryDisplayHeight()
            return CGPoint(x: cgPoint.x, y: primaryHeight - cgPoint.y)
        }
        return window.convertPoint(toScreen: event.locationInWindow)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let localPoint = convert(event.locationInWindow, from: nil)
        let startedOnHandle = isPointInToolbarDragHandle(localPoint)

        // Double-click on non-text blank area continues to copy the image.
        if event.clickCount == 2 && !startedOnHandle {
            onCopyImageOnly?()
            return
        }

        isPointerTrackingDrag = true
        isDraggingWindow = false
        dragStartedOnHandle = startedOnHandle
        dragStartScreenPoint = dragScreenPoint(for: event, in: window)
        dragStartWindowOrigin = window.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPointerTrackingDrag, let window else { return }
        let currentScreenPoint = dragScreenPoint(for: event, in: window)
        let dx = currentScreenPoint.x - dragStartScreenPoint.x
        let dy = currentScreenPoint.y - dragStartScreenPoint.y

        if !isDraggingWindow && hypot(dx, dy) >= Self.dragThreshold {
            isDraggingWindow = true
            DarkroomTooltipController.shared.hideImmediately()
            pushClosedHandIfNeeded()
        }

        if isDraggingWindow {
            let nextOrigin = CGPoint(
                x: dragStartWindowOrigin.x + dx,
                y: dragStartWindowOrigin.y + dy
            )
            window.setFrameOrigin(nextOrigin)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isPointerTrackingDrag else { return }
        let wasDragging = isDraggingWindow
        let wasHandle = dragStartedOnHandle
        isPointerTrackingDrag = false
        isDraggingWindow = false
        dragStartedOnHandle = false
        popClosedHandIfNeeded()

        if !wasDragging && !wasHandle {
            clearTextSelection()
        }

        if let window {
            let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if !bounds.contains(localPoint) {
                isHovered = false
                NSCursor.arrow.set()
            } else {
                updateCursor(forLocalPoint: localPoint)
            }
        }
    }

    private func pushClosedHandIfNeeded() {
        guard !pushedClosedHandCursor else { return }
        pushedClosedHandCursor = true
        NSCursor.closedHand.push()
    }

    private func popClosedHandIfNeeded() {
        guard pushedClosedHandCursor else { return }
        pushedClosedHandCursor = false
        NSCursor.pop()
    }

    // MARK: - Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu(title: L10n.tr("pin.menu.title"))
        appendPinnedActionMenuItems(to: menu, includeTextSelectionCopy: true)
        return menu
    }

    private func appendPinnedActionMenuItems(to menu: NSMenu, includeTextSelectionCopy: Bool) {
        if includeTextSelectionCopy, let selected = selectedRecognizedText(), !selected.isEmpty {
            let copySelectedItem = NSMenuItem(
                title: L10n.tr("pin.menu.copySelected"),
                action: #selector(handleMenuCopySelectedText),
                keyEquivalent: ""
            )
            copySelectedItem.target = self
            menu.addItem(copySelectedItem)
        }

        if let allText = allRecognizedText(), !allText.isEmpty {
            let copyAllItem = NSMenuItem(
                title: L10n.tr("pin.menu.copyAll"),
                action: #selector(handleMenuCopyAllText),
                keyEquivalent: ""
            )
            copyAllItem.target = self
            menu.addItem(copyAllItem)
        }

        let copyImageItem = NSMenuItem(
            title: L10n.tr("pin.menu.copyImage"),
            action: #selector(handleMenuCopyImage),
            keyEquivalent: ""
        )
        copyImageItem.target = self
        menu.addItem(copyImageItem)

        if toolbarModel.hasRecognizedText {
            let toggleOCRItem = NSMenuItem(
                title: toolbarModel.isOCREnabled ? L10n.tr("pin.menu.disableOCR") : L10n.tr("pin.menu.enableOCR"),
                action: #selector(handleMenuToggleOCR),
                keyEquivalent: ""
            )
            toggleOCRItem.target = self
            menu.addItem(toggleOCRItem)
        }

        menu.addItem(.separator())

        if toolbarModel.scalePercent != 100 {
            let resetZoomItem = NSMenuItem(
                title: L10n.tr("pin.menu.resetZoom", toolbarModel.scalePercent),
                action: #selector(handleMenuResetZoom),
                keyEquivalent: ""
            )
            resetZoomItem.target = self
            menu.addItem(resetZoomItem)
        }

        let editItem = NSMenuItem(
            title: L10n.tr("pin.menu.edit"),
            action: #selector(handleMenuEdit),
            keyEquivalent: ""
        )
        editItem.target = self
        menu.addItem(editItem)

        let saveItem = NSMenuItem(
            title: L10n.tr("pin.menu.save"),
            action: #selector(handleMenuSave),
            keyEquivalent: ""
        )
        saveItem.target = self
        menu.addItem(saveItem)

        menu.addItem(.separator())

        let closeItem = NSMenuItem(
            title: L10n.tr("pin.menu.close"),
            action: #selector(handleMenuClose),
            keyEquivalent: ""
        )
        closeItem.target = self
        menu.addItem(closeItem)
    }

    @objc private func handleMenuCopySelectedText() {
        if let selected = selectedRecognizedText(), !selected.isEmpty {
            onCopyText?(selected, false)
        }
    }

    @objc private func handleMenuCopyAllText() {
        copyAllRecognizedText()
    }

    @objc private func handleMenuCopyImage() {
        onCopyImageOnly?()
    }

    @objc private func handleMenuToggleOCR() {
        toggleOCRMode()
    }

    @objc private func handleMenuResetZoom() {
        onResetZoom?()
    }

    @objc private func handleMenuEdit() {
        onEdit?()
    }

    @objc private func handleMenuSave() {
        onSave?()
    }

    @objc private func handleMenuClose() {
        onClose?()
    }
}

// MARK: - Non-Interactive Continuous Border & Zoom Badge Overlays

@MainActor
private final class ContinuousBorderOverlayView: NSView {
    var isHighlighted: Bool = false {
        didSet { updateBorderStyle() }
    }

    init(frame frameRect: NSRect, cornerRadius: CGFloat) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        updateBorderStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    private func updateBorderStyle() {
        layer?.borderWidth = isHighlighted ? 1.5 : 1.0
        layer?.borderColor = (isHighlighted ? DarkroomTheme.nsAccentAmber : DarkroomTheme.nsBorderHairline).cgColor
    }
}

@MainActor
private final class ZoomBadgePillView: NSView {
    private let label = NSTextField(labelWithString: "100%")

    var text: String = "100%" {
        didSet {
            label.stringValue = text
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = DarkroomTheme.nsSurfacePanel.withAlphaComponent(0.92).cgColor
        layer?.cornerRadius = 4.0
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.0
        layer?.borderColor = DarkroomTheme.nsBorderHairline.cgColor
        isHidden = true
        alphaValue = 0

        label.font = DarkroomTheme.nsMonoFont(size: 11, weight: .semibold)
        label.textColor = DarkroomTheme.nsTextPrimary
        label.alignment = .center
        label.isBezeled = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override var intrinsicContentSize: NSSize {
        let textSize = label.intrinsicContentSize
        return NSSize(width: ceil(textSize.width) + 14, height: ceil(textSize.height) + 6)
    }

    override func layout() {
        super.layout()
        let textSize = label.intrinsicContentSize
        label.frame = CGRect(
            x: (bounds.width - textSize.width) / 2.0,
            y: (bounds.height - textSize.height) / 2.0,
            width: textSize.width,
            height: textSize.height
        )
    }
}

// MARK: - Compact Darkroom Hover Toolbar

@MainActor
@Observable
internal final class PinnedHoverToolbarModel {
    var isOCREnabled: Bool = true
    var isAnalyzingOCR: Bool = true
    var hasRecognizedText: Bool = false
    var isCompactWidth: Bool = false
    var scalePercent: Int = 100

    var onToggleOCR: (() -> Void)?
    var onCopyAllText: (() -> Void)?
    var onEdit: (() -> Void)?
    var onSave: (() -> Void)?
    var onCopyImageAndClose: (() -> Void)?
    var onClose: (() -> Void)?
}

private struct PinnedHoverToolbarView: View {
    let model: PinnedHoverToolbarModel

    var body: some View {
        HStack(spacing: 3) {
            if !model.isCompactWidth {
                PinnedDragGripHandle()
                    .darkroomTooltip(L10n.tr("pin.tooltip.drag"))
            }

            if !model.isCompactWidth || model.hasRecognizedText {
                DarkroomToolbarIconButton(
                    systemName: "text.viewfinder",
                    tooltip: ocrToggleTooltip,
                    isSelected: model.isOCREnabled && model.hasRecognizedText,
                    isEnabled: model.hasRecognizedText || model.isAnalyzingOCR,
                    size: 24,
                    action: { model.onToggleOCR?() }
                )
            }

            if model.hasRecognizedText {
                DarkroomToolbarIconButton(
                    systemName: "doc.on.doc",
                    tooltip: L10n.tr("pin.tooltip.copyAll"),
                    size: 24,
                    action: { model.onCopyAllText?() }
                )
            }

            if !model.isCompactWidth {
                HairlineDivider(.vertical, length: 14)
                    .padding(.horizontal, 2)

                DarkroomToolbarIconButton(
                    systemName: "pencil",
                    tooltip: L10n.tr("pin.tooltip.edit"),
                    size: 24,
                    action: { model.onEdit?() }
                )
                DarkroomToolbarIconButton(
                    systemName: "square.and.arrow.down",
                    tooltip: L10n.tr("pin.tooltip.save"),
                    size: 24,
                    action: { model.onSave?() }
                )
            }

            DarkroomToolbarIconButton(
                systemName: "checkmark",
                tooltip: L10n.tr("pin.tooltip.copyAndClose"),
                tint: DarkroomTheme.semanticConfirm,
                size: 24,
                action: { model.onCopyImageAndClose?() }
            )
            DarkroomToolbarIconButton(
                systemName: "xmark",
                tooltip: L10n.tr("pin.tooltip.close"),
                tint: DarkroomTheme.semanticDanger,
                size: 24,
                action: { model.onClose?() }
            )
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
        .fixedSize()
    }

    private var ocrToggleTooltip: String {
        if model.isAnalyzingOCR {
            return L10n.tr("pin.ocr.analyzing")
        }
        if !model.hasRecognizedText {
            return L10n.tr("pin.ocr.none")
        }
        return model.isOCREnabled ? L10n.tr("pin.ocr.disable") : L10n.tr("pin.ocr.enable")
    }
}

private struct PinnedDragGripHandle: View {
    var body: some View {
        VStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2.5) {
                    Circle()
                        .fill(DarkroomTheme.textMuted)
                        .frame(width: 2.2, height: 2.2)
                    Circle()
                        .fill(DarkroomTheme.textMuted)
                        .frame(width: 2.2, height: 2.2)
                }
            }
        }
        .frame(width: 14, height: 24)
        .contentShape(Rectangle())
    }
}
