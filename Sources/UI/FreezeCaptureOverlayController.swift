import AppKit
import CoreGraphics
import SwiftUI

public enum ToolbarPlacement {
    public enum DockRegion: Equatable, Sendable {
        case below
        case above
        case rightOutside
        case leftOutside
        case belowCompact
        case aboveCompact
        case insideBottom
    }

    public enum HorizontalAnchor: Equatable, Sendable {
        case leading(x: CGFloat)
        case trailing(x: CGFloat)
    }

    public enum VerticalAnchor: Equatable, Sendable {
        /// Locks the toolbar top edge (`maxY` in AppKit view coordinates); subbar expands downward.
        case topEdge(y: CGFloat)
        /// Locks the toolbar bottom edge (`minY` in AppKit view coordinates); subbar expands upward.
        case bottomEdge(y: CGFloat)
    }

    public struct Plan: Equatable, Sendable {
        public let region: DockRegion
        public let frame: CGRect
        public let horizontalAnchor: HorizontalAnchor
        public let verticalAnchor: VerticalAnchor
        public let expandsSubbarUpward: Bool

        public var isCompletelyOutsideSelection: Bool {
            switch region {
            case .below, .above, .rightOutside, .leftOutside:
                return true
            case .belowCompact, .aboveCompact, .insideBottom:
                return false
            }
        }
    }

    /// Computes an outside-first placement plan for the floating toolbar in AppKit view-local coordinates
    /// (`y = 0` at bottom), trying in order: below → above → right outside → left outside →
    /// compact below/above (main bar outside) → inside bottom fallback.
    public static func plan(
        selectionRect: CGRect,
        toolbarSize: CGSize,
        compactHeight: CGFloat? = nil,
        expandedHeight: CGFloat? = nil,
        bounds: CGRect,
        margin: CGFloat = 10,
        edgeInset: CGFloat = 8
    ) -> Plan {
        let width = max(1, toolbarSize.width)
        let currentHeight = max(1, toolbarSize.height)
        let compactH = max(1, compactHeight ?? min(currentHeight, 40))
        let expandedH = max(currentHeight, expandedHeight ?? currentHeight)

        let maxX = max(edgeInset, bounds.width - width - edgeInset)
        let alignedX = min(max(edgeInset, selectionRect.maxX - width), maxX)
        let fitsExpandedVerticallyInBounds = bounds.height >= expandedH + edgeInset * 2

        // 1. Completely outside below selection (fits full expanded height)
        let belowTopY = selectionRect.minY - margin
        if belowTopY - expandedH >= edgeInset {
            let y = belowTopY - currentHeight
            return Plan(
                region: .below,
                frame: CGRect(x: alignedX, y: y, width: width, height: currentHeight),
                horizontalAnchor: .trailing(x: alignedX + width),
                verticalAnchor: .topEdge(y: belowTopY),
                expandsSubbarUpward: false
            )
        }

        // 2. Completely outside above selection (fits full expanded height; expands upward so mainBar stays fixed)
        let aboveBottomY = selectionRect.maxY + margin
        if aboveBottomY + expandedH <= bounds.height - edgeInset {
            return Plan(
                region: .above,
                frame: CGRect(x: alignedX, y: aboveBottomY, width: width, height: currentHeight),
                horizontalAnchor: .trailing(x: alignedX + width),
                verticalAnchor: .bottomEdge(y: aboveBottomY),
                expandsSubbarUpward: true
            )
        }

        // 3. Completely outside to the right of selection
        let rightX = selectionRect.maxX + margin
        if fitsExpandedVerticallyInBounds && rightX + width <= bounds.width - edgeInset {
            let bottomY = max(edgeInset, min(selectionRect.minY, bounds.height - edgeInset - expandedH))
            return Plan(
                region: .rightOutside,
                frame: CGRect(x: rightX, y: bottomY, width: width, height: currentHeight),
                horizontalAnchor: .leading(x: rightX),
                verticalAnchor: .bottomEdge(y: bottomY),
                expandsSubbarUpward: true
            )
        }

        // 4. Completely outside to the left of selection
        let leftTrailingX = selectionRect.minX - margin
        let leftX = leftTrailingX - width
        if fitsExpandedVerticallyInBounds && leftX >= edgeInset {
            let bottomY = max(edgeInset, min(selectionRect.minY, bounds.height - edgeInset - expandedH))
            return Plan(
                region: .leftOutside,
                frame: CGRect(x: leftX, y: bottomY, width: width, height: currentHeight),
                horizontalAnchor: .trailing(x: leftTrailingX),
                verticalAnchor: .bottomEdge(y: bottomY),
                expandsSubbarUpward: true
            )
        }

        // 5. Main bar outside below selection when bottom margin fits single-row bar (e.g. Dock gap)
        if fitsExpandedVerticallyInBounds && selectionRect.minY - margin - compactH >= edgeInset {
            let bottomY = edgeInset
            return Plan(
                region: .belowCompact,
                frame: CGRect(x: alignedX, y: bottomY, width: width, height: currentHeight),
                horizontalAnchor: .trailing(x: alignedX + width),
                verticalAnchor: .bottomEdge(y: bottomY),
                expandsSubbarUpward: true
            )
        }

        // 6. Main bar outside above selection when top margin fits single-row bar
        if fitsExpandedVerticallyInBounds && selectionRect.maxY + margin + compactH <= bounds.height - edgeInset {
            let topY = bounds.height - edgeInset
            let y = topY - currentHeight
            return Plan(
                region: .aboveCompact,
                frame: CGRect(x: alignedX, y: y, width: width, height: currentHeight),
                horizontalAnchor: .trailing(x: alignedX + width),
                verticalAnchor: .topEdge(y: topY),
                expandsSubbarUpward: false
            )
        }

        // 7. Full-screen / maximized fallback: dock cleanly inside bottom-right of selection
        let insideInset: CGFloat = 14
        let insideX = min(max(edgeInset, selectionRect.maxX - insideInset - width), maxX)
        let maxBottomY = max(edgeInset, bounds.height - expandedH - edgeInset)
        let insideBottomY = min(max(insideInset, selectionRect.minY + insideInset), maxBottomY)
        return Plan(
            region: .insideBottom,
            frame: CGRect(x: insideX, y: insideBottomY, width: width, height: currentHeight),
            horizontalAnchor: .trailing(x: insideX + width),
            verticalAnchor: .bottomEdge(y: insideBottomY),
            expandsSubbarUpward: true
        )
    }

    /// Computes the AppKit view-local frame (`y=0` at bottom) for the floating annotation toolbar,
    /// keeping the main bar anchored cleanly outside `selectionRect` whenever space permits.
    public static func computeFrame(
        selectionRect: CGRect,
        toolbarSize: CGSize,
        bounds: CGRect,
        margin: CGFloat = 10
    ) -> CGRect {
        plan(
            selectionRect: selectionRect,
            toolbarSize: toolbarSize,
            compactHeight: toolbarSize.height,
            expandedHeight: toolbarSize.height,
            bounds: bounds,
            margin: margin
        ).frame
    }

    /// Clamps a manually dragged toolbar origin so the full toolbar stays within `bounds`.
    public static func clampOrigin(
        _ origin: CGPoint,
        toolbarSize: CGSize,
        bounds: CGRect,
        edgeInset: CGFloat = 8
    ) -> CGPoint {
        let maxX = max(edgeInset, bounds.width - toolbarSize.width - edgeInset)
        let maxY = max(edgeInset, bounds.height - toolbarSize.height - edgeInset)
        return CGPoint(
            x: min(max(edgeInset, origin.x), maxX),
            y: min(max(edgeInset, origin.y), maxY)
        )
    }

    /// Decides whether a manually positioned toolbar should expand its style subbar upward so toggling
    /// an annotation tool keeps the main bar fixed and fully on-screen.
    public static func shouldExpandUpwardAfterManualDrag(
        toolbarFrame: CGRect,
        subbarExtraHeight: CGFloat,
        bounds: CGRect,
        edgeInset: CGFloat = 8
    ) -> Bool {
        let spaceBelow = toolbarFrame.minY - edgeInset
        let spaceAbove = (bounds.height - edgeInset) - toolbarFrame.maxY
        if spaceBelow >= subbarExtraHeight {
            return false
        }
        return spaceAbove >= spaceBelow
    }

    /// Returns `true` when the toolbar overlaps (or sits flush against) the selection region and should
    /// fade out while the user actively drags a line, box, arrow, or brush stroke.
    public static func shouldHideDuringDrawing(
        toolbarFrame: CGRect,
        selectionRect: CGRect,
        proximityPadding: CGFloat = 2
    ) -> Bool {
        guard !toolbarFrame.isNull, !toolbarFrame.isEmpty,
              !selectionRect.isNull, !selectionRect.isEmpty else {
            return false
        }
        return toolbarFrame.intersects(selectionRect.insetBy(dx: -proximityPadding, dy: -proximityPadding))
    }
}

@MainActor
public final class FreezeCaptureOverlayController {
    public enum Mode {
        case region
        case window
    }

    public struct ScrollLaunchRequest {
        public let cgRect: CGRect
        public let appKitRect: CGRect
        public let screen: NSScreen
        public let initialImage: CGImage
        public let targetWindow: WindowInfo?

        public init(
            cgRect: CGRect,
            appKitRect: CGRect,
            screen: NSScreen,
            initialImage: CGImage,
            targetWindow: WindowInfo? = nil
        ) {
            self.cgRect = cgRect
            self.appKitRect = appKitRect
            self.screen = screen
            self.initialImage = initialImage
            self.targetWindow = targetWindow
        }
    }

    private var panels: [CGDirectDisplayID: KeyableOverlayPanel] = [:]
    private var canvasViews: [CGDirectDisplayID: FreezeOverlayCanvasView] = [:]
    private var session: FrozenSession?
    private var mode: Mode = .region
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private weak var shortcutManager: ShortcutManager?
    private var previousFrontmostApp: NSRunningApplication?

    private var onCompleteCopy: ((CGImage) -> Void)?
    private var onCompleteSave: ((CGImage) -> Void)?
    private var onCompletePin: ((CGImage, CGRect) -> Void)?
    private var onStartScroll: ((ScrollLaunchRequest) -> Void)?
    private var onCancel: (() -> Void)?
    private var onCopyText: ((String, Bool) -> Void)?

    public init(shortcutManager: ShortcutManager? = nil) {
        self.shortcutManager = shortcutManager
    }

    public var isActive: Bool { !panels.isEmpty }
    internal var canvasViewsForTesting: [CGDirectDisplayID: FreezeOverlayCanvasView] { canvasViews }
    internal var panelsForTesting: [CGDirectDisplayID: KeyableOverlayPanel] { panels }

    public func present(
        session: FrozenSession,
        mode: Mode,
        onCompleteCopy: @escaping (CGImage) -> Void,
        onCompleteSave: @escaping (CGImage) -> Void,
        onCompletePin: @escaping (CGImage, CGRect) -> Void,
        onStartScroll: @escaping (ScrollLaunchRequest) -> Void,
        onCancel: @escaping () -> Void,
        onCopyText: ((String, Bool) -> Void)? = nil,
        captureWindowImage: ((WindowInfo, CGFloat) async -> CGImage?)? = nil
    ) {
        dismiss(restoreFocus: false)

        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }

        self.session = session
        self.mode = mode
        self.onCompleteCopy = onCompleteCopy
        self.onCompleteSave = onCompleteSave
        self.onCompletePin = onCompletePin
        self.onStartScroll = onStartScroll
        self.onCancel = onCancel
        self.onCopyText = onCopyText

        for (displayID, capture) in session.displays {
            let panel = KeyableOverlayPanel(contentRect: capture.screenFrame)
            let canvas = FreezeOverlayCanvasView(
                frame: NSRect(origin: .zero, size: capture.screenFrame.size),
                capture: capture,
                windows: session.windows,
                mode: mode
            )
            canvas.onRequestWindowImage = captureWindowImage

            canvas.onDidBeginInteraction = { [weak self] activeDisplayID in
                self?.clearSelectionOnOtherDisplays(except: activeDisplayID)
            }
            canvas.onConfirm = { [weak self] image in
                self?.finishCopy(image)
            }
            canvas.onSave = { [weak self] image in
                self?.finishSave(image)
            }
            canvas.onPin = { [weak self] image, appKitRect in
                self?.finishPin(image, at: appKitRect)
            }
            canvas.onScrollCapture = { [weak self] request in
                self?.finishToScroll(request)
            }
            canvas.onCancel = { [weak self] in
                self?.cancel()
            }
            canvas.onCopyText = { [weak self] text, isAll in
                ClipboardService.copyText(text)
                self?.onCopyText?(text, isAll)
            }

            panel.onEscapeKey = { [weak canvas] in
                canvas?.handleEscapeKey()
            }

            panel.contentView = canvas
            panel.makeFirstResponder(canvas)
            panel.orderFrontRegardless()
            panels[displayID] = panel
            canvasViews[displayID] = canvas
        }

        NSApp.activate(ignoringOtherApps: true)
        let mouseLoc = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }),
           let panel = panels[CoordinateConverter.displayID(for: screen)] {
            panel.makeKeyAndOrderFront(nil)
            if let canvas = canvasViews[CoordinateConverter.displayID(for: screen)] {
                panel.makeFirstResponder(canvas)
            }
        } else if let firstPanel = panels.values.first {
            firstPanel.makeKeyAndOrderFront(nil)
        }

        handleGlobalMouseMoved(mouseLoc)

        shortcutManager?.registerSessionKeys(
            onEscape: { [weak self] in
                self?.handleEscapePressed()
            },
            onReturn: nil
        )

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if self.handleLocalKeyDown(event) {
                return nil
            }
            return event
        }

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.handleGlobalMouseMoved(NSEvent.mouseLocation)
            return event
        }
    }

    public func dismiss(restoreFocus: Bool = true) {
        DarkroomTooltipController.shared.hideImmediately()
        shortcutManager?.unregisterSessionKeys()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        for canvas in canvasViews.values {
            canvas.cleanupOCR()
            canvas.cleanupSignatureCreator()
        }
        for panel in panels.values {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        canvasViews.removeAll()
        session = nil

        if restoreFocus, let prev = previousFrontmostApp {
            previousFrontmostApp = nil
            prev.activate()
        } else if !restoreFocus {
            previousFrontmostApp = nil
        }
    }

    internal func handleEscapePressedForTesting() {
        handleEscapePressed()
    }

    internal func handleGlobalMouseMovedForTesting(_ globalPoint: CGPoint) {
        handleGlobalMouseMoved(globalPoint)
    }

    private func handleGlobalMouseMoved(_ globalPoint: CGPoint) {
        let hasLockedSelection = canvasViews.values.contains { $0.hasSelection }
        for (displayID, canvas) in canvasViews {
            if canvas.capture.screenFrame.contains(globalPoint) {
                canvas.updateHover(atGlobalPoint: globalPoint)
                if !hasLockedSelection, let panel = panels[displayID], !panel.isKeyWindow {
                    panel.makeKey()
                    panel.makeFirstResponder(canvas)
                }
            } else {
                canvas.clearHoverIfIdle()
            }
        }
    }

    private func handleEscapePressed() {
        if canvasViews.values.contains(where: { $0.isSignatureCreatorPresented }) {
            return
        }
        let activeCanvas = canvasViews.values.first(where: { $0.hasSelection }) ?? canvasViews.values.first
        if let activeCanvas {
            activeCanvas.handleEscapeKey()
        } else {
            cancel()
        }
    }

    private func clearSelectionOnOtherDisplays(except activeID: CGDirectDisplayID) {
        for (id, view) in canvasViews where id != activeID {
            view.resetSelection()
        }
        if let panel = panels[activeID] {
            panel.makeKey()
        }
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> Bool {
        if canvasViews.values.contains(where: { $0.isSignatureCreatorPresented }) {
            return false
        }
        // Let active editable annotation NSTextView handle typing & IME cleanly,
        // without letting read-only VisionKit selection views bypass Cmd+C / Esc handling.
        if let firstResponder = NSApp.keyWindow?.firstResponder as? NSTextView, firstResponder.isEditable {
            return false
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let activeCanvas = canvasViews.values.first(where: { $0.hasSelection }) ?? canvasViews.values.first

        if event.keyCode == 51 || event.keyCode == 117 { // Delete / Forward Delete
            if activeCanvas?.deleteSelectedSignature() == true {
                return true
            }
        }
        if event.keyCode == 53 { // Escape
            activeCanvas?.handleEscapeKey()
            return true
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
            activeCanvas?.triggerConfirm()
            return true
        }
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "z" {
            activeCanvas?.triggerUndo()
            return true
        }
        if flags == [.command, .shift] && event.charactersIgnoringModifiers?.lowercased() == "z" {
            activeCanvas?.triggerRedo()
            return true
        }
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "s" {
            activeCanvas?.triggerSave()
            return true
        }
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "a" {
            if activeCanvas?.selectAllRecognizedText() == true {
                return true
            }
        }
        if flags == [.command, .shift] && event.charactersIgnoringModifiers?.lowercased() == "c" {
            if let all = activeCanvas?.allRecognizedText(), !all.isEmpty {
                ClipboardService.copyText(all)
                onCopyText?(all, true)
                return true
            }
        }
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "c" {
            if let selected = activeCanvas?.selectedRecognizedText(), !selected.isEmpty {
                ClipboardService.copyText(selected)
                onCopyText?(selected, false)
                return true
            }
            activeCanvas?.triggerConfirm()
            return true
        }
        return false
    }

    private func finishCopy(_ image: CGImage) {
        let cb = onCompleteCopy
        dismiss(restoreFocus: true)
        cb?(image)
    }

    private func finishSave(_ image: CGImage) {
        let cb = onCompleteSave
        dismiss(restoreFocus: false)
        cb?(image)
    }

    private func finishPin(_ image: CGImage, at appKitRect: CGRect) {
        let cb = onCompletePin
        dismiss(restoreFocus: true)
        cb?(image, appKitRect)
    }

    private func finishToScroll(_ request: ScrollLaunchRequest) {
        let cb = onStartScroll
        if let win = request.targetWindow {
            dismiss(restoreFocus: false)
            WindowFocusService.raiseWindow(win)
        } else {
            dismiss(restoreFocus: true)
        }
        cb?(request)
    }

    private func cancel() {
        let cb = onCancel
        dismiss(restoreFocus: true)
        cb?()
    }
}

// MARK: - FreezeOverlayCanvasView

@MainActor
internal final class FreezeOverlayCanvasView: NSView {
    private enum SelectionPhase {
        case idle
        case draggingNew(start: CGPoint)
        case selected
        case movingSelection(offsetFromOrigin: CGPoint)
        case resizing(handle: ResizeHandle, anchorRect: CGRect)
    }

    private enum ResizeHandle: CaseIterable {
        case topLeft, topCenter, topRight
        case middleLeft, middleRight
        case bottomLeft, bottomCenter, bottomRight

        func cursor() -> NSCursor {
            switch self {
            case .topLeft, .bottomRight, .topRight, .bottomLeft:
                return .crosshair
            case .topCenter, .bottomCenter:
                return .resizeUpDown
            case .middleLeft, .middleRight:
                return .resizeLeftRight
            }
        }
    }

    let capture: FrozenDisplayCapture
    let windows: [WindowInfo]
    let mode: FreezeCaptureOverlayController.Mode

    var onDidBeginInteraction: ((CGDirectDisplayID) -> Void)?
    var onConfirm: ((CGImage) -> Void)?
    var onSave: ((CGImage) -> Void)?
    var onPin: ((CGImage, CGRect) -> Void)?
    var onScrollCapture: ((FreezeCaptureOverlayController.ScrollLaunchRequest) -> Void)?
    var onCancel: (() -> Void)?
    var onCopyText: ((String, Bool) -> Void)?
    var onRequestWindowImage: ((WindowInfo, CGFloat) async -> CGImage?)?

    private var phase: SelectionPhase = .idle
    private var selectionRect: CGRect = .zero
    private var hoveredWindow: WindowInfo?
    private var currentMousePoint: CGPoint?
    private var lockedWindowInfo: WindowInfo?
    private var lockedWindowImage: CGImage?
    private var pendingWindowCaptureTask: Task<CGImage?, Never>?
    private var windowCaptureGeneration: UInt64 = 0
    private var isAwaitingExport = false

    private let annotationCanvas = AnnotationCanvasView(showsBaseImage: false)
    private let signatureCreator = TrackpadSignaturePanelController()
    private let textSelectionOverlay: LiveTextSelectionOverlayView
    private var ocrTask: Task<Void, Never>?
    private var ocrGeneration: UInt64 = 0
    private var lastOCRSelectionRect: CGRect = .null
    private var lastOCRUsedLockedWindow = false
    private let toolbarModel = ToolbarViewModel(showScrollButton: true, showPinButton: true, showsDragHandle: true)
    private var toolbarHostingView: NSHostingView<FloatingToolbarView>?
    private var toolbarLayoutConstraints: [NSLayoutConstraint] = []
    private var manualToolbarLeadingConstraint: NSLayoutConstraint?
    private var manualToolbarVerticalConstraint: NSLayoutConstraint?
    private var manualToolbarVerticalUsesTopAnchor = false
    private var currentToolbarPlan: ToolbarPlacement.Plan?
    private var hasManualToolbarPosition = false
    private var isToolbarHiddenForDrawing = false
    private var isDimensionBadgeHiddenForDrawing = false
    private var dragStartToolbarFrame: CGRect?
    private var didMoveToolbarDuringDrag = false
    private var trackingArea: NSTrackingArea?
    private var lastCursorToolbarFrame: CGRect = .null

    private let frozenImageLayer = CALayer()
    private let scrimLayer = CAShapeLayer()
    private let hoverFillLayer = CAShapeLayer()
    private let crosshairLayer = CAShapeLayer()
    private let lockedWindowLayer = CALayer()
    private let frameLayer = CAShapeLayer()
    private let bracketsLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()

    private let topPromptBadge = FreezeOverlayPillBadgeView(style: .prompt)
    private let dimensionBadge = FreezeOverlayPillBadgeView(style: .label)
    private let coordBadge = FreezeOverlayPillBadgeView(style: .coord)

    var hasSelection: Bool {
        selectionRect.width >= 6 && selectionRect.height >= 6
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var hoveredWindowForTesting: WindowInfo? { hoveredWindow }
    var selectionRectForTesting: CGRect { selectionRect }
    var lockedWindowImageForTesting: CGImage? { lockedWindowImage }

    init(
        frame: NSRect,
        capture: FrozenDisplayCapture,
        windows: [WindowInfo],
        mode: FreezeCaptureOverlayController.Mode,
        preferLiveTextOverlay: Bool = true
    ) {
        self.capture = capture
        self.windows = windows
        self.mode = mode
        self.textSelectionOverlay = LiveTextSelectionOverlayView(
            frame: .zero,
            trackingImageView: nil,
            preferLiveTextOverlay: preferLiveTextOverlay
        )
        super.init(frame: frame)
        wantsLayer = true
        setupLayers()
        setupSubsystems()
        updateOverlayVisuals()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLayers() {
        let disabledActions: [String: CAAction] = [
            "path": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull(),
            "hidden": NSNull(),
            "lineWidth": NSNull(),
        ]

        frozenImageLayer.actions = disabledActions
        frozenImageLayer.contents = capture.image
        frozenImageLayer.contentsGravity = .resize
        frozenImageLayer.magnificationFilter = .nearest
        frozenImageLayer.minificationFilter = .nearest
        frozenImageLayer.zPosition = -2

        scrimLayer.actions = disabledActions
        scrimLayer.fillRule = .evenOdd
        scrimLayer.fillColor = DarkroomTheme.nsScrimOverlay.cgColor
        scrimLayer.zPosition = 0

        hoverFillLayer.actions = disabledActions
        hoverFillLayer.fillColor = DarkroomTheme.nsAccentAmber.withAlphaComponent(0.10).cgColor
        hoverFillLayer.zPosition = 0.5

        crosshairLayer.actions = disabledActions
        crosshairLayer.fillColor = nil
        crosshairLayer.strokeColor = DarkroomTheme.nsAccentAmber.withAlphaComponent(0.45).cgColor
        crosshairLayer.lineWidth = 0.75
        crosshairLayer.lineDashPattern = [4, 4]
        crosshairLayer.zPosition = 1

        lockedWindowLayer.actions = disabledActions
        lockedWindowLayer.contentsGravity = .resize
        lockedWindowLayer.magnificationFilter = .nearest
        lockedWindowLayer.minificationFilter = .nearest
        lockedWindowLayer.zPosition = 2
        lockedWindowLayer.isHidden = true

        frameLayer.actions = disabledActions
        frameLayer.fillColor = nil
        frameLayer.strokeColor = DarkroomTheme.nsAccentAmber.cgColor
        frameLayer.lineWidth = 1.5
        frameLayer.zPosition = 5

        bracketsLayer.actions = disabledActions
        bracketsLayer.fillColor = nil
        bracketsLayer.strokeColor = DarkroomTheme.nsTextPrimary.cgColor
        bracketsLayer.lineWidth = 2.4
        bracketsLayer.lineCap = .square
        bracketsLayer.zPosition = 6

        handlesLayer.actions = disabledActions
        handlesLayer.fillColor = DarkroomTheme.nsAccentAmber.cgColor
        handlesLayer.strokeColor = DarkroomTheme.nsBgCanvas.cgColor
        handlesLayer.lineWidth = 1.0
        handlesLayer.zPosition = 7

        layer?.addSublayer(frozenImageLayer)
        layer?.addSublayer(scrimLayer)
        layer?.addSublayer(hoverFillLayer)
        layer?.addSublayer(crosshairLayer)
        layer?.addSublayer(lockedWindowLayer)
        layer?.addSublayer(frameLayer)
        layer?.addSublayer(bracketsLayer)
        layer?.addSublayer(handlesLayer)

        topPromptBadge.wantsLayer = true
        topPromptBadge.layer?.zPosition = 8
        topPromptBadge.isHidden = true
        dimensionBadge.wantsLayer = true
        dimensionBadge.layer?.zPosition = 8
        dimensionBadge.isHidden = true
        coordBadge.wantsLayer = true
        coordBadge.layer?.zPosition = 8
        coordBadge.isHidden = true

        addSubview(topPromptBadge)
        addSubview(dimensionBadge)
        addSubview(coordBadge)
    }

    private func setupSubsystems() {
        textSelectionOverlay.wantsLayer = true
        textSelectionOverlay.layer?.zPosition = 3.5
        textSelectionOverlay.isHidden = true
        textSelectionOverlay.shouldAllowBeginAtLocalPoint = { [weak self] localPoint in
            guard let self, case .selected = self.phase, self.toolbarModel.activeTool == nil else {
                return false
            }
            let canvasPoint = self.convert(localPoint, from: self.textSelectionOverlay)
            if self.hitTestHandle(at: canvasPoint) != nil {
                return false
            }
            if let host = self.toolbarHostingView,
               !host.isHidden,
               !self.isToolbarHiddenForDrawing,
               host.frame.insetBy(dx: -4, dy: -4).contains(canvasPoint) {
                return false
            }
            return true
        }
        textSelectionOverlay.onAugmentContextMenu = { [weak self] menu in
            guard let self else { return }
            if !menu.items.isEmpty {
                menu.addItem(.separator())
            }
            if let all = self.allRecognizedText(), !all.isEmpty {
                let item = NSMenuItem(title: L10n.tr("freeze.menu.copyAllText"), action: #selector(self.handleMenuCopyAllText), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
            let copyImg = NSMenuItem(title: L10n.tr("freeze.menu.copyAndClose"), action: #selector(self.handleMenuConfirmCopy), keyEquivalent: "")
            copyImg.target = self
            menu.addItem(copyImg)
            let pinItem = NSMenuItem(title: L10n.tr("freeze.menu.pin"), action: #selector(self.handleMenuPin), keyEquivalent: "")
            pinItem.target = self
            menu.addItem(pinItem)
        }
        addSubview(textSelectionOverlay)

        annotationCanvas.wantsLayer = true
        annotationCanvas.layer?.zPosition = 4
        annotationCanvas.isHidden = true
        annotationCanvas.onDocumentChanged = { [weak self] doc in
            self?.toolbarModel.canUndo = doc.canUndo
            self?.toolbarModel.canRedo = doc.canRedo
        }
        annotationCanvas.onDrawingStateChanged = { [weak self] isDrawing in
            self?.setDrawingOverlayObscurationHidden(isDrawing)
        }
        annotationCanvas.onSignatureSelectionChanged = { [weak self] placed in
            guard let self, let placed, self.toolbarModel.activeTool == .signature else { return }
            self.toolbarModel.syncStyleFromSelectedSignature(color: placed.color, strokeWidth: placed.strokeWidth)
            self.annotationCanvas.setCurrentStyleSilently(self.toolbarModel.style)
        }
        addSubview(annotationCanvas)

        toolbarModel.onSelectTool = { [weak self] tool in
            guard let self else { return }
            self.annotationCanvas.activeTool = tool
            self.textSelectionOverlay.isSelectionEnabled = (tool == nil)
            self.window?.invalidateCursorRects(for: self)
        }
        toolbarModel.onCopyAllText = { [weak self] in
            self?.copyAllRecognizedText()
        }
        toolbarModel.onStyleChanged = { [weak self] style in
            self?.annotationCanvas.currentStyle = style
        }
        toolbarModel.onInsertSignature = { [weak self] signature in
            guard let self else { return }
            self.toolbarModel.signatureStore.select(id: signature.id)
            _ = self.annotationCanvas.insertSignature(signature)
        }
        toolbarModel.onCreateSignature = { [weak self] in
            guard let self else { return }
            let overlayTopLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            self.signatureCreator.present(
                relativeTo: self.window,
                level: overlayTopLevel,
                onComplete: { [weak self] saved in
                    guard let self else { return }
                    self.toolbarModel.signatureStore.add(saved)
                    if self.toolbarModel.activeTool != .signature {
                        self.toolbarModel.selectTool(.signature)
                    }
                    _ = self.annotationCanvas.insertSignature(saved)
                    self.window?.makeKey()
                },
                onCancel: { [weak self] in
                    self?.window?.makeKey()
                }
            )
        }
        toolbarModel.onDeleteSignature = { [weak self] id in
            self?.toolbarModel.signatureStore.delete(id: id)
        }
        toolbarModel.onUndo = { [weak self] in
            self?.annotationCanvas.undo()
        }
        toolbarModel.onSave = { [weak self] in
            self?.triggerSave()
        }
        toolbarModel.onPin = { [weak self] in
            self?.triggerPin()
        }
        toolbarModel.onScrollCapture = { [weak self] in
            self?.triggerScrollCapture()
        }
        toolbarModel.onCancel = { [weak self] in
            self?.onCancel?()
        }
        toolbarModel.onConfirm = { [weak self] in
            self?.triggerConfirm()
        }
        toolbarModel.onDragBegan = { [weak self] in
            self?.handleToolbarDragBegan()
        }
        toolbarModel.onDragChanged = { [weak self] delta in
            self?.handleToolbarDragChanged(delta)
        }
        toolbarModel.onDragEnded = { [weak self] in
            self?.handleToolbarDragEnded()
        }
        toolbarModel.onResetPosition = { [weak self] in
            self?.handleToolbarResetPosition()
        }

        let host = NSHostingView(rootView: FloatingToolbarView(model: toolbarModel))
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.layer?.zPosition = 10
        host.setContentHuggingPriority(.required, for: .horizontal)
        host.setContentHuggingPriority(.required, for: .vertical)
        host.setContentCompressionResistancePriority(.required, for: .horizontal)
        host.setContentCompressionResistancePriority(.required, for: .vertical)
        host.isHidden = true
        addSubview(host)
        toolbarHostingView = host
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateOverlayVisuals()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        let shouldYieldSelectionCursor: Bool = {
            guard case .selected = phase,
                  toolbarModel.activeTool == nil,
                  textSelectionOverlay.hasRecognizedText,
                  hasSelection else {
                return false
            }
            return true
        }()

        if !shouldYieldSelectionCursor {
            for region in plannedCursorRegions() {
                addCursorRect(region.rect, cursor: region.cursor.nsCursor)
            }
            return
        }

        // Keep crosshair outside selectionRect and arrow on toolbar, while letting Live Text
        // show its native I-beam cursor over recognized text inside selectionRect.
        let excludedSelection = selectionRect.intersection(bounds)
        for region in plannedCursorRegions() {
            if region.cursor == .arrow {
                addCursorRect(region.rect, cursor: .arrow)
                continue
            }
            let r = region.rect
            if !r.intersects(excludedSelection) {
                addCursorRect(r, cursor: .crosshair)
                continue
            }
            let cut = r.intersection(excludedSelection)
            let strips = [
                CGRect(x: r.minX, y: r.minY, width: r.width, height: cut.minY - r.minY),
                CGRect(x: r.minX, y: cut.maxY, width: r.width, height: r.maxY - cut.maxY),
                CGRect(x: r.minX, y: cut.minY, width: cut.minX - r.minX, height: cut.height),
                CGRect(x: cut.maxX, y: cut.minY, width: r.maxX - cut.maxX, height: cut.height),
            ]
            for strip in strips where strip.width > 0 && strip.height > 0 {
                addCursorRect(strip, cursor: .crosshair)
            }
        }
    }

    override func layout() {
        super.layout()
        // Toolbar frame is resolved by Auto Layout; refresh cursor regions once it settles.
        syncCursorRectsIfNeeded()
    }

    private var visibleToolbarFrame: CGRect? {
        guard case .selected = phase,
              let host = toolbarHostingView,
              !host.isHidden,
              !isToolbarHiddenForDrawing else {
            return nil
        }
        return host.frame
    }

    func plannedCursorRegions() -> [(rect: CGRect, cursor: OverlayCursorKind)] {
        CursorRegionPlanner.regions(bounds: bounds, toolbarFrame: visibleToolbarFrame)
    }

    private func syncCursorRectsIfNeeded() {
        let current = visibleToolbarFrame ?? .null
        guard current != lastCursorToolbarFrame else { return }
        lastCursorToolbarFrame = current
        window?.invalidateCursorRects(for: self)
    }

    var toolbarViewForTesting: NSView? { toolbarHostingView }
    var toolbarModelForTesting: ToolbarViewModel { toolbarModel }
    var annotationCanvasForTesting: AnnotationCanvasView { annotationCanvas }
    var textSelectionOverlayForTesting: LiveTextSelectionOverlayView { textSelectionOverlay }
    var toolbarPlanForTesting: ToolbarPlacement.Plan? { currentToolbarPlan }
    var isToolbarHiddenForDrawingForTesting: Bool { isToolbarHiddenForDrawing }
    var hasManualToolbarPositionForTesting: Bool { hasManualToolbarPosition }

    var hasActiveTextSelection: Bool {
        textSelectionOverlay.hasActiveSelection
    }

    func selectedRecognizedText() -> String? {
        textSelectionOverlay.selectedText
    }

    func allRecognizedText() -> String? {
        textSelectionOverlay.allText
    }

    @discardableResult
    func selectAllRecognizedText() -> Bool {
        guard case .selected = phase, toolbarModel.activeTool == nil else { return false }
        return textSelectionOverlay.selectAllText()
    }

    func clearTextSelection() {
        textSelectionOverlay.clearSelection()
    }

    func copyAllRecognizedText() {
        guard let all = allRecognizedText(), !all.isEmpty else { return }
        onCopyText?(all, true)
    }

    func cleanupOCR() {
        ocrTask?.cancel()
        ocrTask = nil
        textSelectionOverlay.cleanup()
    }

    var isSignatureCreatorPresented: Bool {
        signatureCreator.isPresented
    }

    func cleanupSignatureCreator() {
        signatureCreator.dismiss(notifyCancel: false)
    }

    @discardableResult
    func deleteSelectedSignature() -> Bool {
        annotationCanvas.deleteSelectedSignature()
    }

    internal func applyOCRResultForTesting(_ result: PinnedImageOCRResult) {
        ocrTask?.cancel()
        ocrTask = nil
        textSelectionOverlay.isSelectionEnabled = (toolbarModel.activeTool == nil)
        textSelectionOverlay.applyOCRResult(result)
        textSelectionOverlay.isHidden = !hasSelection
        toolbarModel.hasRecognizedText = result.hasText
        window?.invalidateCursorRects(for: self)
    }

    internal func shouldRouteToTextOverlay(at local: CGPoint, modifierFlags: NSEvent.ModifierFlags = NSEvent.modifierFlags) -> Bool {
        guard case .selected = phase,
              toolbarModel.activeTool == nil,
              !textSelectionOverlay.isHidden,
              selectionRect.contains(local),
              hitTestHandle(at: local) == nil else {
            return false
        }
        let overlayPoint = textSelectionOverlay.convert(local, from: self)
        return textSelectionOverlay.hasText(at: overlayPoint, modifierFlags: modifierFlags)
    }

    @objc private func handleMenuCopyAllText() {
        copyAllRecognizedText()
    }

    @objc private func handleMenuConfirmCopy() {
        triggerConfirm()
    }

    @objc private func handleMenuPin() {
        triggerPin()
    }

    func applySelectionForTesting(_ rect: CGRect) {
        selectionRect = rect.intersection(bounds)
        commitSelectionReady()
    }

    func resetSelection() {
        clearLockedWindowImage()
        cancelAndClearOCR()
        cleanupSignatureCreator()
        annotationCanvas.deselectSignature()
        annotationCanvas.cancelActiveDrawingIfNeeded()
        setDrawingOverlayObscurationHidden(false, animated: false)
        hasManualToolbarPosition = false
        currentToolbarPlan = nil
        dragStartToolbarFrame = nil
        didMoveToolbarDuringDrag = false
        phase = .idle
        selectionRect = .zero
        hoveredWindow = nil
        toolbarModel.activeTool = nil
        toolbarModel.hasRecognizedText = false
        toolbarModel.expandsSubbarUpward = false
        toolbarModel.isUsingAutoStrokeWidth = true
        toolbarModel.isUsingAutoFontSize = true
        annotationCanvas.activeTool = nil
        annotationCanvas.document.clear()
        annotationCanvas.isHidden = true
        textSelectionOverlay.isHidden = true
        toolbarHostingView?.isHidden = true
        updateOverlayVisuals()
    }

    func handleEscapeKey() {
        annotationCanvas.cancelActiveDrawingIfNeeded()
        if annotationCanvas.isEditingText {
            annotationCanvas.cancelActiveTextIfNeeded()
            return
        }
        if annotationCanvas.hasSelectedSignature {
            annotationCanvas.deselectSignature()
            return
        }
        if textSelectionOverlay.hasActiveSelection {
            textSelectionOverlay.clearSelection()
            return
        }
        clearLockedWindowImage()
        cancelAndClearOCR()
        cleanupSignatureCreator()
        onCancel?()
    }

    private func runAfterWindowCaptureReady(_ action: @escaping @MainActor () -> Void) {
        if let task = pendingWindowCaptureTask, lockedWindowImage == nil {
            guard !isAwaitingExport else { return }
            isAwaitingExport = true
            Task { @MainActor [weak self] in
                _ = await task.value
                guard let self else { return }
                self.isAwaitingExport = false
                action()
            }
        } else {
            action()
        }
    }

    func triggerConfirm() {
        runAfterWindowCaptureReady { [weak self] in
            guard let self else { return }
            guard let image = self.exportSelectedImage() else {
                self.onCancel?()
                return
            }
            self.onConfirm?(image)
        }
    }

    func triggerSave() {
        runAfterWindowCaptureReady { [weak self] in
            guard let self, let image = self.exportSelectedImage() else { return }
            self.onSave?(image)
        }
    }

    func triggerPin() {
        runAfterWindowCaptureReady { [weak self] in
            guard let self, let image = self.exportSelectedImage(), self.hasSelection else { return }
            let appKitRect = self.selectionAppKitGlobalRect()
            self.onPin?(image, appKitRect)
        }
    }

    func triggerScrollCapture() {
        runAfterWindowCaptureReady { [weak self] in
            guard let self, self.hasSelection,
                  let screen = CoordinateConverter.screen(containingAppKitRect: self.selectionAppKitGlobalRect()),
                  let cropped = self.cropRawSelectionImage() else {
                return
            }
            let appKitRect = self.selectionAppKitGlobalRect()
            let cgRect = CoordinateConverter.appKitToCG(appKitRect, primaryDisplayHeight: CoordinateConverter.primaryDisplayHeight())
            let req = FreezeCaptureOverlayController.ScrollLaunchRequest(
                cgRect: cgRect,
                appKitRect: appKitRect,
                screen: screen,
                initialImage: cropped,
                targetWindow: self.lockedWindowInfo
            )
            self.onScrollCapture?(req)
        }
    }

    func triggerUndo() {
        annotationCanvas.undo()
    }

    func triggerRedo() {
        annotationCanvas.redo()
    }

    // MARK: - GPU Visuals Rendering

    private var isDraggingNew: Bool {
        if case .draggingNew = phase { return true }
        return false
    }

    private func updateOverlayVisuals() {
        syncCursorRectsIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        frozenImageLayer.frame = bounds
        scrimLayer.frame = bounds
        hoverFillLayer.frame = bounds
        crosshairLayer.frame = bounds
        frameLayer.frame = bounds
        bracketsLayer.frame = bounds
        handlesLayer.frame = bounds

        let cutoutRect: CGRect? = {
            if selectionRect.width >= 2 && selectionRect.height >= 2 {
                return selectionRect
            }
            if mode == .window, let win = hoveredWindow {
                return localRect(fromAppKitGlobal: win.appKitFrame).intersection(bounds)
            }
            return nil
        }()

        // 1. Scrim mask outside selection or hovered window
        let scrimPath = CGMutablePath()
        scrimPath.addRect(bounds)
        if let cutout = cutoutRect, !cutout.isNull, !cutout.isEmpty {
            scrimPath.addRect(cutout)
        }
        scrimLayer.path = scrimPath

        // 2. Mode prompt banner in window selection mode while idle
        if case .idle = phase, mode == .window {
            let promptSize = topPromptBadge.update(text: L10n.tr("freeze.windowPrompt"))
            topPromptBadge.frame = CGRect(
                x: bounds.midX - promptSize.width / 2,
                y: bounds.height - 54,
                width: promptSize.width,
                height: promptSize.height
            )
            topPromptBadge.isHidden = false
        } else {
            topPromptBadge.isHidden = true
        }

        // 3. Selection / Window Viewfinder Frame, Corner Brackets, Handles & Dimension Badge
        if let cutout = cutoutRect, !cutout.isNull, !cutout.isEmpty {
            let isLockedSelection = hasSelection || isDraggingNew
            let isWindowHover = !isLockedSelection && mode == .window && hoveredWindow != nil

            hoverFillLayer.path = isWindowHover ? CGPath(rect: cutout, transform: nil) : nil
            crosshairLayer.path = nil
            coordBadge.isHidden = true

            frameLayer.lineWidth = isWindowHover ? 2.5 : 1.5
            let strokeOffset: CGFloat = isWindowHover ? -1.25 : -0.75
            frameLayer.path = CGPath(rect: cutout.insetBy(dx: strokeOffset, dy: strokeOffset), transform: nil)

            let leg = min(14, min(cutout.width, cutout.height) * 0.28)
            if leg >= 4 {
                let insetRect = cutout.insetBy(dx: -1.5, dy: -1.5)
                let bPath = CGMutablePath()
                bPath.move(to: CGPoint(x: insetRect.minX, y: insetRect.minY + leg))
                bPath.addLine(to: CGPoint(x: insetRect.minX, y: insetRect.minY))
                bPath.addLine(to: CGPoint(x: insetRect.minX + leg, y: insetRect.minY))

                bPath.move(to: CGPoint(x: insetRect.maxX - leg, y: insetRect.minY))
                bPath.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.minY))
                bPath.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.minY + leg))

                bPath.move(to: CGPoint(x: insetRect.minX, y: insetRect.maxY - leg))
                bPath.addLine(to: CGPoint(x: insetRect.minX, y: insetRect.maxY))
                bPath.addLine(to: CGPoint(x: insetRect.minX + leg, y: insetRect.maxY))

                bPath.move(to: CGPoint(x: insetRect.maxX - leg, y: insetRect.maxY))
                bPath.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.maxY))
                bPath.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.maxY - leg))
                bracketsLayer.path = bPath
            } else {
                bracketsLayer.path = nil
            }

            if case .selected = phase, lockedWindowImage != nil, hasSelection {
                lockedWindowLayer.frame = selectionRect
                lockedWindowLayer.isHidden = false
            } else {
                lockedWindowLayer.isHidden = true
            }

            if case .selected = phase {
                let hPath = CGMutablePath()
                for handle in ResizeHandle.allCases {
                    let pt = handlePoint(for: handle, in: cutout)
                    hPath.addRect(CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7))
                }
                handlesLayer.path = hPath
            } else {
                handlesLayer.path = nil
            }

            let pxW = Int((cutout.width * capture.scaleFactor).rounded())
            let pxH = Int((cutout.height * capture.scaleFactor).rounded())
            let label: String
            if !isLockedSelection, let win = hoveredWindow, !win.ownerName.isEmpty {
                label = L10n.tr("freeze.windowBadge", win.ownerName, Int(cutout.width), Int(cutout.height))
            } else {
                label = "\(Int(cutout.width)) × \(Int(cutout.height))  (\(pxW)×\(pxH)px)"
            }
            let badgeSize = dimensionBadge.update(text: label)
            var badgeY = cutout.maxY + 7
            if badgeY + badgeSize.height > bounds.height - 6 {
                badgeY = max(6, cutout.maxY - badgeSize.height - 8)
            }
            let badgeX = min(max(6, cutout.minX), max(6, bounds.width - badgeSize.width - 6))
            dimensionBadge.frame = CGRect(x: badgeX, y: badgeY, width: badgeSize.width, height: badgeSize.height)
            dimensionBadge.isHidden = false
        } else {
            hoverFillLayer.path = nil
            lockedWindowLayer.isHidden = true
            frameLayer.path = nil
            bracketsLayer.path = nil
            handlesLayer.path = nil
            dimensionBadge.isHidden = true

            if mode == .region, let pt = currentMousePoint {
                let cPath = CGMutablePath()
                cPath.move(to: CGPoint(x: 0, y: pt.y))
                cPath.addLine(to: CGPoint(x: bounds.width, y: pt.y))
                cPath.move(to: CGPoint(x: pt.x, y: 0))
                cPath.addLine(to: CGPoint(x: pt.x, y: bounds.height))
                crosshairLayer.path = cPath

                let coordText = "X:\(Int(pt.x)) Y:\(Int(bounds.height - pt.y))"
                let sz = coordBadge.update(text: coordText)
                coordBadge.frame = CGRect(
                    x: min(pt.x + 14, bounds.width - sz.width - 18),
                    y: max(8, pt.y - sz.height - 18),
                    width: sz.width,
                    height: sz.height
                )
                coordBadge.isHidden = false
            } else {
                crosshairLayer.path = nil
                coordBadge.isHidden = true
            }
        }
    }

    // MARK: - Mouse & Event Handling

    func updateHover(atGlobalPoint globalPoint: CGPoint) {
        let local = CGPoint(
            x: globalPoint.x - capture.screenFrame.origin.x,
            y: globalPoint.y - capture.screenFrame.origin.y
        )
        guard bounds.contains(local) else {
            clearHoverIfIdle()
            return
        }
        currentMousePoint = local

        if case .idle = phase, mode == .window {
            let hit = WindowSnapshotService.hitTest(appKitPoint: globalPoint, windows: windows)
            if hit != hoveredWindow {
                hoveredWindow = hit
                updateOverlayVisuals()
            }
        } else if case .idle = phase, mode == .region {
            updateOverlayVisuals()
        }
    }

    func clearHoverIfIdle() {
        guard case .idle = phase else { return }
        var changed = false
        if hoveredWindow != nil {
            hoveredWindow = nil
            changed = true
        }
        if currentMousePoint != nil {
            currentMousePoint = nil
            changed = true
        }
        if changed {
            updateOverlayVisuals()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(atGlobalPoint: NSEvent.mouseLocation)
    }

    override func mouseExited(with event: NSEvent) {
        clearHoverIfIdle()
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        onDidBeginInteraction?(capture.displayID)

        if case .selected = phase {
            if let host = toolbarHostingView,
               !host.isHidden,
               !isToolbarHiddenForDrawing,
               host.frame.insetBy(dx: -4, dy: -4).contains(local) {
                return
            }

            if let handle = hitTestHandle(at: local) {
                annotationCanvas.cancelActiveDrawingIfNeeded()
                annotationCanvas.commitActiveTextIfNeeded()
                cancelAndClearOCR()
                setDrawingOverlayObscurationHidden(false, animated: false)
                clearLockedWindowImage()
                phase = .resizing(handle: handle, anchorRect: selectionRect)
                toolbarHostingView?.isHidden = true
                updateOverlayVisuals()
                return
            }

            if toolbarModel.activeTool != nil {
                annotationCanvas.commitActiveTextIfNeeded()
                return
            }

            if selectionRect.contains(local) {
                if event.clickCount == 2 {
                    triggerConfirm()
                    return
                }
                textSelectionOverlay.clearSelection()
                setDrawingOverlayObscurationHidden(false, animated: false)
                clearLockedWindowImage()
                phase = .movingSelection(offsetFromOrigin: CGPoint(x: local.x - selectionRect.minX, y: local.y - selectionRect.minY))
                toolbarHostingView?.isHidden = true
                updateOverlayVisuals()
                return
            }

            // Clicked outside existing selection (with no annotation tool active): start new selection
            resetSelection()
        }

        // Start dragging a new selection (or window-lock on mouseUp if no drag distance)
        setDrawingOverlayObscurationHidden(false, animated: false)
        phase = .draggingNew(start: local)
        selectionRect = CGRect(origin: local, size: .zero)
        toolbarHostingView?.isHidden = true
        updateOverlayVisuals()
    }

    override func mouseDragged(with event: NSEvent) {
        let local = clampedToBounds(convert(event.locationInWindow, from: nil))

        switch phase {
        case let .draggingNew(start):
            selectionRect = CGRect(
                x: min(start.x, local.x),
                y: min(start.y, local.y),
                width: abs(local.x - start.x),
                height: abs(local.y - start.y)
            ).intersection(bounds)
            updateOverlayVisuals()

        case let .movingSelection(offset):
            var origin = CGPoint(x: local.x - offset.x, y: local.y - offset.y)
            origin.x = min(max(0, origin.x), max(0, bounds.width - selectionRect.width))
            origin.y = min(max(0, origin.y), max(0, bounds.height - selectionRect.height))
            if origin != selectionRect.origin {
                cancelAndClearOCR()
            }
            selectionRect.origin = origin
            updateAnnotationCanvasFrame()
            updateOverlayVisuals()

        case let .resizing(handle, anchor):
            selectionRect = resizedRect(anchor: anchor, handle: handle, to: local)
            updateAnnotationCanvasFrame()
            updateOverlayVisuals()

        default:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch phase {
        case let .draggingNew(start):
            let end = clampedToBounds(convert(event.locationInWindow, from: nil))
            let dist = hypot(end.x - start.x, end.y - start.y)
            if dist < 5, mode == .window {
                let globalClickPt = CGPoint(
                    x: capture.screenFrame.origin.x + end.x,
                    y: capture.screenFrame.origin.y + end.y
                )
                let targetWin = hoveredWindow ?? WindowSnapshotService.hitTest(appKitPoint: globalClickPt, windows: windows)
                if let win = targetWin {
                    let fullWinLocal = localRect(fromAppKitGlobal: win.appKitFrame)
                    let winLocal = fullWinLocal.intersection(bounds)
                    if !winLocal.isNull && winLocal.width >= 10 && winLocal.height >= 10 {
                        clearLockedWindowImage()
                        hoveredWindow = win
                        lockedWindowInfo = win
                        selectionRect = winLocal
                        commitSelectionReady()
                        beginUnobstructedWindowCapture(for: win, fullLocalRect: fullWinLocal, clippedLocalRect: winLocal)
                        return
                    }
                }
            }
            if selectionRect.width >= 10 && selectionRect.height >= 10 {
                commitSelectionReady()
            } else {
                resetSelection()
            }

        case .movingSelection, .resizing:
            commitSelectionReady()

        default:
            break
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if case .selected = phase {
            if let host = toolbarHostingView,
               !host.isHidden,
               !isToolbarHiddenForDrawing,
               host.frame.insetBy(dx: -4, dy: -4).contains(local) {
                return host.hitTest(local) ?? self
            }
            if hitTestHandle(at: local) != nil {
                return self
            }
            if toolbarModel.activeTool != nil, !annotationCanvas.isHidden, annotationCanvas.frame.contains(local) {
                return annotationCanvas.hitTest(local) ?? annotationCanvas
            }
            if shouldRouteToTextOverlay(at: local), let textHit = textSelectionOverlay.hitTest(local) {
                return textHit
            }
        }
        return self
    }

    private func commitSelectionReady() {
        phase = .selected
        hasManualToolbarPosition = false
        dragStartToolbarFrame = nil
        didMoveToolbarDuringDrag = false
        setDrawingOverlayObscurationHidden(false, animated: false)
        let rawCropped = cropRawSelectionImage()
        if let rawCropped {
            annotationCanvas.setBaseImage(rawCropped)
        }
        updateAnnotationCanvasFrame()
        annotationCanvas.deselectSignature()
        toolbarModel.applyRecommendedSizing(forLogicalSize: selectionRect.size)
        annotationCanvas.setCurrentStyleSilently(toolbarModel.style)
        annotationCanvas.isHidden = false
        textSelectionOverlay.isHidden = false
        textSelectionOverlay.isSelectionEnabled = (toolbarModel.activeTool == nil)
        layoutToolbar()
        toolbarHostingView?.isHidden = false
        updateOverlayVisuals()

        let usingLockedWindow = (lockedWindowImage != nil)
        if let rawCropped,
           (lastOCRSelectionRect != selectionRect || lastOCRUsedLockedWindow != usingLockedWindow || !textSelectionOverlay.hasRecognizedText) {
            startOCRForSelection(image: rawCropped, selectionRect: selectionRect, usingLockedWindow: usingLockedWindow)
        }
    }

    private func updateAnnotationCanvasFrame() {
        annotationCanvas.frame = selectionRect
        textSelectionOverlay.frame = selectionRect
        textSelectionOverlay.syncGeometry()
    }

    private func cancelAndClearOCR() {
        ocrGeneration &+= 1
        ocrTask?.cancel()
        ocrTask = nil
        lastOCRSelectionRect = .null
        lastOCRUsedLockedWindow = false
        textSelectionOverlay.clearOCRResult()
        textSelectionOverlay.isHidden = true
        toolbarModel.hasRecognizedText = false
    }

    private func startOCRForSelection(image: CGImage, selectionRect: CGRect, usingLockedWindow: Bool) {
        ocrGeneration &+= 1
        let gen = ocrGeneration
        ocrTask?.cancel()
        lastOCRSelectionRect = selectionRect
        lastOCRUsedLockedWindow = usingLockedWindow
        textSelectionOverlay.clearOCRResult()
        toolbarModel.hasRecognizedText = false

        ocrTask = Task { @MainActor [weak self] in
            let result = await ImageOCRService.analyze(image: image)
            guard !Task.isCancelled,
                  let self,
                  self.ocrGeneration == gen,
                  case .selected = self.phase else {
                return
            }
            self.textSelectionOverlay.isSelectionEnabled = (self.toolbarModel.activeTool == nil)
            self.textSelectionOverlay.applyOCRResult(result)
            self.textSelectionOverlay.isHidden = false
            self.toolbarModel.hasRecognizedText = result.hasText
            self.window?.invalidateCursorRects(for: self)
        }
    }

    private func layoutToolbar() {
        guard let host = toolbarHostingView else { return }
        NSLayoutConstraint.deactivate(toolbarLayoutConstraints)
        toolbarLayoutConstraints.removeAll()
        manualToolbarLeadingConstraint = nil
        manualToolbarVerticalConstraint = nil

        let fitted = host.fittingSize
        let compactHeight: CGFloat = 38
        let expandedHeight = max(80, ceil(fitted.height))
        let currentSize = CGSize(
            width: max(ceil(fitted.width), 488),
            height: max(ceil(fitted.height), compactHeight)
        )

        let plan = ToolbarPlacement.plan(
            selectionRect: selectionRect,
            toolbarSize: currentSize,
            compactHeight: compactHeight,
            expandedHeight: expandedHeight,
            bounds: bounds,
            margin: 10,
            edgeInset: 8
        )
        currentToolbarPlan = plan
        toolbarModel.expandsSubbarUpward = plan.expandsSubbarUpward

        let horizontalConstraint: NSLayoutConstraint
        switch plan.horizontalAnchor {
        case let .leading(x):
            horizontalConstraint = host.leadingAnchor.constraint(equalTo: leadingAnchor, constant: x)
        case let .trailing(x):
            horizontalConstraint = host.trailingAnchor.constraint(equalTo: leadingAnchor, constant: x)
        }
        horizontalConstraint.priority = .defaultHigh

        let leadingGuard = host.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8)
        let trailingGuard = host.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)
        let topGuard = host.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8)
        let bottomGuard = host.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8)

        let verticalConstraint: NSLayoutConstraint
        switch plan.verticalAnchor {
        case let .topEdge(y):
            let topOffsetFromViewTop = bounds.height - y
            verticalConstraint = host.topAnchor.constraint(equalTo: topAnchor, constant: topOffsetFromViewTop)
        case let .bottomEdge(y):
            verticalConstraint = host.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -y)
        }
        verticalConstraint.priority = .defaultHigh

        toolbarLayoutConstraints = [
            horizontalConstraint,
            verticalConstraint,
            leadingGuard,
            trailingGuard,
            topGuard,
            bottomGuard,
        ]
        NSLayoutConstraint.activate(toolbarLayoutConstraints)
    }

    private func setDrawingOverlayObscurationHidden(_ hidden: Bool, animated: Bool = true) {
        guard let host = toolbarHostingView else { return }
        if hidden {
            DarkroomTooltipController.shared.hideImmediately()
            let shouldHideToolbar = !host.isHidden && ToolbarPlacement.shouldHideDuringDrawing(
                toolbarFrame: host.frame,
                selectionRect: selectionRect
            )
            let shouldHideBadge = !dimensionBadge.isHidden && ToolbarPlacement.shouldHideDuringDrawing(
                toolbarFrame: dimensionBadge.frame,
                selectionRect: selectionRect,
                proximityPadding: 0
            )
            isToolbarHiddenForDrawing = shouldHideToolbar
            isDimensionBadgeHiddenForDrawing = shouldHideBadge
            guard shouldHideToolbar || shouldHideBadge else { return }

            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.11
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    if shouldHideToolbar {
                        host.animator().alphaValue = 0.0
                    }
                    if shouldHideBadge {
                        dimensionBadge.animator().alphaValue = 0.0
                    }
                }
            } else {
                if shouldHideToolbar { host.alphaValue = 0.0 }
                if shouldHideBadge { dimensionBadge.alphaValue = 0.0 }
            }
            syncCursorRectsIfNeeded()
        } else {
            let needsToolbarRestore = isToolbarHiddenForDrawing || host.alphaValue < 0.99
            let needsBadgeRestore = isDimensionBadgeHiddenForDrawing || dimensionBadge.alphaValue < 0.99
            isToolbarHiddenForDrawing = false
            isDimensionBadgeHiddenForDrawing = false
            guard needsToolbarRestore || needsBadgeRestore else { return }

            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.15
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    if needsToolbarRestore {
                        host.animator().alphaValue = 1.0
                    }
                    if needsBadgeRestore {
                        dimensionBadge.animator().alphaValue = 1.0
                    }
                }
            } else {
                if needsToolbarRestore { host.alphaValue = 1.0 }
                if needsBadgeRestore { dimensionBadge.alphaValue = 1.0 }
            }
            syncCursorRectsIfNeeded()
        }
    }

    private func handleToolbarDragBegan() {
        guard let host = toolbarHostingView, !host.isHidden else { return }
        layoutSubtreeIfNeeded()
        dragStartToolbarFrame = host.frame
        didMoveToolbarDuringDrag = false
    }

    private func handleToolbarDragChanged(_ delta: CGSize) {
        guard let host = toolbarHostingView, let startFrame = dragStartToolbarFrame else { return }
        if !didMoveToolbarDuringDrag && hypot(delta.width, delta.height) < 1.0 {
            return
        }
        didMoveToolbarDuringDrag = true
        hasManualToolbarPosition = true

        let currentSize = CGSize(
            width: max(1, host.frame.width > 1 ? host.frame.width : host.fittingSize.width),
            height: max(1, host.frame.height > 1 ? host.frame.height : host.fittingSize.height)
        )
        let clampedOrigin = ToolbarPlacement.clampOrigin(
            CGPoint(x: startFrame.origin.x + delta.width, y: startFrame.origin.y + delta.height),
            toolbarSize: currentSize,
            bounds: bounds,
            edgeInset: 8
        )
        applyManualToolbarOrigin(
            clampedOrigin,
            toolbarSize: currentSize,
            useTopAnchor: !toolbarModel.expandsSubbarUpward
        )
    }

    private func handleToolbarDragEnded() {
        defer {
            dragStartToolbarFrame = nil
            didMoveToolbarDuringDrag = false
        }
        guard didMoveToolbarDuringDrag, let host = toolbarHostingView else { return }
        layoutSubtreeIfNeeded()
        let currentFrame = host.frame

        if toolbarModel.activeTool == nil {
            let expandUp = ToolbarPlacement.shouldExpandUpwardAfterManualDrag(
                toolbarFrame: currentFrame,
                subbarExtraHeight: 42,
                bounds: bounds,
                edgeInset: 8
            )
            toolbarModel.expandsSubbarUpward = expandUp
            applyManualToolbarOrigin(
                currentFrame.origin,
                toolbarSize: currentFrame.size,
                useTopAnchor: !expandUp
            )
        }
        syncCursorRectsIfNeeded()
    }

    private func handleToolbarResetPosition() {
        hasManualToolbarPosition = false
        dragStartToolbarFrame = nil
        didMoveToolbarDuringDrag = false
        layoutToolbar()
        layoutSubtreeIfNeeded()
        syncCursorRectsIfNeeded()
    }

    private func applyManualToolbarOrigin(_ origin: CGPoint, toolbarSize: CGSize, useTopAnchor: Bool) {
        guard let host = toolbarHostingView else { return }
        let targetTopConstant = bounds.height - (origin.y + toolbarSize.height)
        let targetBottomConstant = -origin.y

        if let leading = manualToolbarLeadingConstraint,
           let vertical = manualToolbarVerticalConstraint,
           manualToolbarVerticalUsesTopAnchor == useTopAnchor {
            leading.constant = origin.x
            vertical.constant = useTopAnchor ? targetTopConstant : targetBottomConstant
        } else {
            NSLayoutConstraint.deactivate(toolbarLayoutConstraints)
            toolbarLayoutConstraints.removeAll()

            let leading = host.leadingAnchor.constraint(equalTo: leadingAnchor, constant: origin.x)
            leading.priority = .defaultHigh
            let leadingGuard = host.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8)
            let trailingGuard = host.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)
            let topGuard = host.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8)
            let bottomGuard = host.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8)

            let vertical: NSLayoutConstraint
            if useTopAnchor {
                vertical = host.topAnchor.constraint(equalTo: topAnchor, constant: targetTopConstant)
            } else {
                vertical = host.bottomAnchor.constraint(equalTo: bottomAnchor, constant: targetBottomConstant)
            }
            vertical.priority = .defaultHigh

            manualToolbarLeadingConstraint = leading
            manualToolbarVerticalConstraint = vertical
            manualToolbarVerticalUsesTopAnchor = useTopAnchor
            toolbarLayoutConstraints = [leading, vertical, leadingGuard, trailingGuard, topGuard, bottomGuard]
            NSLayoutConstraint.activate(toolbarLayoutConstraints)
        }
        layoutSubtreeIfNeeded()
        syncCursorRectsIfNeeded()
    }

    private func clearLockedWindowImage() {
        windowCaptureGeneration &+= 1
        pendingWindowCaptureTask?.cancel()
        pendingWindowCaptureTask = nil
        lockedWindowImage = nil
        lockedWindowInfo = nil
        lockedWindowLayer.contents = nil
        lockedWindowLayer.isHidden = true
        isAwaitingExport = false
    }

    private func beginUnobstructedWindowCapture(
        for win: WindowInfo,
        fullLocalRect: CGRect,
        clippedLocalRect: CGRect
    ) {
        guard let requester = onRequestWindowImage else { return }
        let gen = windowCaptureGeneration
        let scale = capture.scaleFactor
        pendingWindowCaptureTask = Task { @MainActor [weak self] in
            let rawWindowImage = await requester(win, scale)
            guard let self else { return nil }
            if self.windowCaptureGeneration == gen {
                self.pendingWindowCaptureTask = nil
            }
            guard !Task.isCancelled,
                  self.windowCaptureGeneration == gen,
                  self.lockedWindowInfo?.windowID == win.windowID,
                  let rawWindowImage else {
                return nil
            }
            let aligned = WindowCaptureCrop.alignWindowImage(
                rawWindowImage,
                fullLocalRect: fullLocalRect,
                clippedLocalRect: clippedLocalRect
            )
            self.lockedWindowImage = aligned
            self.lockedWindowLayer.contents = aligned
            self.lockedWindowLayer.frame = self.selectionRect
            self.lockedWindowLayer.isHidden = false
            self.annotationCanvas.setBaseImage(aligned)
            self.updateOverlayVisuals()
            if case .selected = self.phase {
                self.startOCRForSelection(image: aligned, selectionRect: self.selectionRect, usingLockedWindow: true)
            }
            return aligned
        }
    }

    // MARK: - Helpers

    private func cropRawSelectionImage() -> CGImage? {
        guard hasSelection else { return nil }
        if let lockedWindowImage {
            return lockedWindowImage
        }
        let pixelRect = CoordinateConverter.viewLocalToImagePixels(
            selectionRect,
            viewSize: bounds.size,
            imageSize: CGSize(width: capture.image.width, height: capture.image.height)
        )
        guard pixelRect.width >= 2, pixelRect.height >= 2 else { return nil }
        return capture.image.cropping(to: pixelRect)
    }

    private func exportSelectedImage() -> CGImage? {
        annotationCanvas.commitActiveTextIfNeeded()
        guard let cropped = cropRawSelectionImage() else { return nil }
        return AnnotationRenderer.exportAnnotatedImage(
            baseImage: cropped,
            document: annotationCanvas.document,
            logicalSize: selectionRect.size
        )
    }

    private func selectionAppKitGlobalRect() -> CGRect {
        CGRect(
            x: capture.screenFrame.origin.x + selectionRect.origin.x,
            y: capture.screenFrame.origin.y + selectionRect.origin.y,
            width: selectionRect.width,
            height: selectionRect.height
        )
    }

    private func localRect(fromAppKitGlobal globalRect: CGRect) -> CGRect {
        CGRect(
            x: globalRect.origin.x - capture.screenFrame.origin.x,
            y: globalRect.origin.y - capture.screenFrame.origin.y,
            width: globalRect.width,
            height: globalRect.height
        )
    }

    private func clampedToBounds(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
    }

    private func handlePoint(for handle: ResizeHandle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .topCenter: return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .middleLeft: return CGPoint(x: rect.minX, y: rect.midY)
        case .middleRight: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .bottomCenter: return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.minY)
        }
    }

    private func hitTestHandle(at point: CGPoint) -> ResizeHandle? {
        for handle in ResizeHandle.allCases {
            let hp = handlePoint(for: handle, in: selectionRect)
            if abs(point.x - hp.x) <= 7 && abs(point.y - hp.y) <= 7 {
                return handle
            }
        }
        return nil
    }

    private func resizedRect(anchor: CGRect, handle: ResizeHandle, to pt: CGPoint) -> CGRect {
        var minX = anchor.minX
        var maxX = anchor.maxX
        var minY = anchor.minY
        var maxY = anchor.maxY

        switch handle {
        case .topLeft:
            minX = min(pt.x, maxX - 12)
            maxY = max(pt.y, minY + 12)
        case .topCenter:
            maxY = max(pt.y, minY + 12)
        case .topRight:
            maxX = max(pt.x, minX + 12)
            maxY = max(pt.y, minY + 12)
        case .middleLeft:
            minX = min(pt.x, maxX - 12)
        case .middleRight:
            maxX = max(pt.x, minX + 12)
        case .bottomLeft:
            minX = min(pt.x, maxX - 12)
            minY = min(pt.y, maxY - 12)
        case .bottomCenter:
            minY = min(pt.y, maxY - 12)
        case .bottomRight:
            maxX = max(pt.x, minX + 12)
            minY = min(pt.y, maxY - 12)
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(bounds)
    }
}

private final class FreezeOverlayPillBadgeView: NSView {
    enum Style {
        case prompt
        case label
        case coord
    }

    private let style: Style
    private var text: String = ""
    private var cachedSize: CGSize = .zero

    private var textAttributes: [NSAttributedString.Key: Any] {
        switch style {
        case .prompt:
            return [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: DarkroomTheme.nsTextPrimary,
            ]
        case .label:
            return [
                .font: DarkroomTheme.nsMonoFont(size: 11, weight: .semibold),
                .foregroundColor: DarkroomTheme.nsTextPrimary,
            ]
        case .coord:
            return [
                .font: DarkroomTheme.nsMonoFont(size: 10.5, weight: .medium),
                .foregroundColor: DarkroomTheme.nsTextPrimary,
            ]
        }
    }

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    @discardableResult
    func update(text: String) -> CGSize {
        if text == self.text, cachedSize != .zero {
            return cachedSize
        }
        self.text = text
        let attr = NSAttributedString(string: text, attributes: textAttributes)
        let sz = attr.size()
        let padH: CGFloat
        let padV: CGFloat
        switch style {
        case .prompt:
            padH = 24
            padV = 12
        case .label:
            padH = 16
            padV = 7
        case .coord:
            padH = 12
            padV = 6
        }
        cachedSize = CGSize(width: ceil(sz.width + padH), height: ceil(sz.height + padV))
        needsDisplay = true
        return cachedSize
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, !text.isEmpty else { return }
        ctx.clear(bounds)
        let corner: CGFloat = style == .prompt ? 5 : 3
        let box = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
        let bgAlpha: CGFloat = style == .coord ? 0.92 : 0.95
        ctx.setFillColor(DarkroomTheme.nsSurfacePanel.withAlphaComponent(bgAlpha).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        if style != .coord {
            ctx.setStrokeColor(DarkroomTheme.nsBorderHairline.cgColor)
            ctx.setLineWidth(1)
            ctx.addPath(path)
            ctx.strokePath()
        }

        let attr = NSAttributedString(string: text, attributes: textAttributes)
        let insetX: CGFloat
        let insetY: CGFloat
        switch style {
        case .prompt:
            insetX = 12
            insetY = 6
        case .label:
            insetX = 8
            insetY = 3.5
        case .coord:
            insetX = 6
            insetY = 3
        }
        attr.draw(at: NSPoint(x: insetX, y: insetY))
    }
}
