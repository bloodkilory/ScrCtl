import AppKit
import CoreGraphics
import Observation
import SwiftUI

public enum RecordingSelectionTarget {
    case region(appKitRect: CGRect, cgRect: CGRect, screen: NSScreen)
    case window(windowInfo: WindowInfo, screen: NSScreen)

    public var appKitRect: CGRect {
        switch self {
        case let .region(rect, _, _): return rect
        case let .window(info, _): return info.appKitFrame
        }
    }

    public var cgRect: CGRect {
        switch self {
        case let .region(_, cgRect, _): return cgRect
        case let .window(info, _): return info.cgFrame
        }
    }

    public var screen: NSScreen {
        switch self {
        case let .region(_, _, screen): return screen
        case let .window(_, screen): return screen
        }
    }
}

@MainActor
@Observable
public final class PreRecordBarModel {
    public var qualityPreset: RecordingQualityPreset
    public var capturesSystemAudio: Bool
    public var outputFormat: RecordingOutputFormat
    public let gifMaxDurationSeconds: Int
    public var dimensionsText: String = ""

    public var onStartRecording: (() -> Void)?
    public var onCancel: (() -> Void)?

    public init(
        qualityPreset: RecordingQualityPreset,
        capturesSystemAudio: Bool,
        outputFormat: RecordingOutputFormat = .mp4,
        gifMaxDurationSeconds: Int = 30
    ) {
        self.qualityPreset = qualityPreset
        self.capturesSystemAudio = capturesSystemAudio
        self.outputFormat = outputFormat
        self.gifMaxDurationSeconds = max(5, gifMaxDurationSeconds)
    }
}

@MainActor
@Observable
public final class ActiveRecordingHUDModel {
    public var elapsedSeconds: Int = 0
    public var isPreparing: Bool = false
    public var requestedFormat: RecordingOutputFormat = .mp4
    public var gifMaxDurationSeconds: Int = 30
    public var didFallBackToMP4: Bool = false
    public var labelText: String = L10n.tr("recording.defaultLabel")
    public var onStop: (() -> Void)?
    public var onCancel: (() -> Void)?

    public var formattedDuration: String {
        let mins = elapsedSeconds / 60
        let secs = elapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public var statusClockText: String {
        if isPreparing {
            return L10n.tr("recording.starting")
        }
        if requestedFormat == .gif && !didFallBackToMP4 {
            return String(format: "%@/%02ds", formattedDuration, gifMaxDurationSeconds)
        }
        return formattedDuration
    }
}

@MainActor
public final class RecordingOverlayController {
    public enum Mode {
        case region
        case window
    }

    private var selectionPanels: [CGDirectDisplayID: KeyableOverlayPanel] = [:]
    private var selectionViews: [CGDirectDisplayID: RecordingSelectionCanvasView] = [:]
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private weak var shortcutManager: ShortcutManager?
    private var previousFrontmostApp: NSRunningApplication?

    private var activeBorderPanel: NonActivatingHUDPanel?
    private var activeHUDPanel: NonActivatingHUDPanel?
    public let activeHUDModel = ActiveRecordingHUDModel()

    private var onSelectionConfirmed: ((RecordingSelectionTarget, RecordingQualityPreset, Bool, RecordingOutputFormat) -> Void)?
    private var onSelectionCancelled: (() -> Void)?

    public init(shortcutManager: ShortcutManager? = nil) {
        self.shortcutManager = shortcutManager
    }

    public var isSelecting: Bool { !selectionPanels.isEmpty }
    internal var activeHUDPanelForTesting: NonActivatingHUDPanel? { activeHUDPanel }
    internal var selectionViewsForTesting: [CGDirectDisplayID: RecordingSelectionCanvasView] { selectionViews }
    internal var selectionPanelsForTesting: [CGDirectDisplayID: KeyableOverlayPanel] { selectionPanels }

    public func presentSelection(
        mode: Mode,
        defaultQuality: RecordingQualityPreset,
        defaultSystemAudio: Bool,
        defaultFormat: RecordingOutputFormat = .mp4,
        gifMaxDurationSeconds: Int = 30,
        onStartRecording: @escaping (RecordingSelectionTarget, RecordingQualityPreset, Bool, RecordingOutputFormat) -> Void,
        onCancel: @escaping () -> Void
    ) {
        dismissAll(restoreFocus: false)

        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }

        self.onSelectionConfirmed = onStartRecording
        self.onSelectionCancelled = onCancel

        let barModel = PreRecordBarModel(
            qualityPreset: defaultQuality,
            capturesSystemAudio: defaultSystemAudio,
            outputFormat: defaultFormat,
            gifMaxDurationSeconds: gifMaxDurationSeconds
        )

        let primaryHeight = CoordinateConverter.primaryDisplayHeight()
        let initialWindows = mode == .window
            ? WindowSnapshotService.captureOnScreenWindows(primaryDisplayHeight: primaryHeight)
            : []
        for screen in NSScreen.screens {
            let did = CoordinateConverter.displayID(for: screen)
            let panel = KeyableOverlayPanel(contentRect: screen.frame)
            let canvas = RecordingSelectionCanvasView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                screen: screen,
                displayID: did,
                primaryDisplayHeight: primaryHeight,
                mode: mode,
                barModel: barModel,
                initialWindows: initialWindows
            )

            canvas.onDidBeginInteraction = { [weak self] activeID in
                self?.clearOtherScreens(except: activeID)
            }
            canvas.onWindowLocked = { [weak self, weak panel] win in
                WindowFocusService.raiseWindow(win)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    guard let self, self.isSelecting else { return }
                    NSApp.activate(ignoringOtherApps: true)
                    panel?.makeKeyAndOrderFront(nil)
                }
            }
            canvas.onStartRecording = { [weak self] target, quality, includeAudio, outputFormat in
                switch target {
                case let .window(win, _):
                    self?.dismissSelection(restoreFocus: false)
                    WindowFocusService.raiseWindow(win)
                case .region:
                    self?.dismissSelection(restoreFocus: true)
                }
                onStartRecording(target, quality, includeAudio, outputFormat)
            }
            canvas.onCancel = { [weak self] in
                self?.cancelSelection()
            }

            panel.onEscapeKey = { [weak self] in
                self?.cancelSelection()
            }

            panel.contentView = canvas
            panel.makeFirstResponder(canvas)
            panel.orderFrontRegardless()
            selectionPanels[did] = panel
            selectionViews[did] = canvas
        }

        NSApp.activate(ignoringOtherApps: true)
        let mouseLoc = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }) {
            let did = CoordinateConverter.displayID(for: screen)
            if let panel = selectionPanels[did] {
                panel.makeKeyAndOrderFront(nil)
                if let canvas = selectionViews[did] {
                    panel.makeFirstResponder(canvas)
                }
            }
        } else {
            selectionPanels.values.first?.makeKeyAndOrderFront(nil)
        }

        handleGlobalMouseMoved(mouseLoc)
        scheduleCursorRefresh()

        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshCursorForCurrentMouseLocation()
            }
        }

        shortcutManager?.registerSessionKeys(
            onEscape: { [weak self] in
                self?.cancelSelection()
            },
            onReturn: nil
        )

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isSelecting else { return event }
            if event.keyCode == 53 { // Escape
                self.cancelSelection()
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Enter starts recording if selected
                if let view = self.selectionViews.values.first(where: { $0.hasSelection }) {
                    view.triggerStartIfReady()
                    return nil
                }
            }
            return event
        }

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.handleGlobalMouseMoved(NSEvent.mouseLocation)
            return event
        }
    }

    internal func handleGlobalMouseMovedForTesting(_ globalPoint: CGPoint) {
        handleGlobalMouseMoved(globalPoint)
    }

    /// AppKit only applies cursor rects once the overlay window is key in the active app; when the
    /// hotkey fires while another app is frontmost, activation can land after the window was ordered
    /// in, leaving the previous app's arrow. Re-assert the region cursor a few times after presenting.
    private func scheduleCursorRefresh() {
        for delay in [0, 60, 180, 400] {
            Task { @MainActor [weak self] in
                if delay > 0 {
                    try? await Task.sleep(for: .milliseconds(delay))
                }
                self?.refreshCursorForCurrentMouseLocation()
            }
        }
    }

    private func refreshCursorForCurrentMouseLocation() {
        guard isSelecting else { return }
        let mouseLoc = NSEvent.mouseLocation
        for (did, canvas) in selectionViews {
            selectionPanels[did]?.invalidateCursorRects(for: canvas)
            if canvas.screen.frame.contains(mouseLoc) {
                canvas.applyCursor(atGlobalPoint: mouseLoc)
            }
        }
    }

    private func handleGlobalMouseMoved(_ globalPoint: CGPoint) {
        let hasLockedSelection = selectionViews.values.contains { $0.hasSelection }
        for (did, canvas) in selectionViews {
            if canvas.screen.frame.contains(globalPoint) {
                canvas.updateHover(atGlobalPoint: globalPoint)
                if !hasLockedSelection, let panel = selectionPanels[did], !panel.isKeyWindow {
                    panel.makeKey()
                    panel.makeFirstResponder(canvas)
                }
                canvas.applyCursor(atGlobalPoint: globalPoint)
            } else {
                canvas.clearHoverIfIdle()
            }
        }
    }

    private func cancelSelection() {
        let cb = onSelectionCancelled
        onSelectionCancelled = nil
        dismissSelection(restoreFocus: true)
        cb?()
    }

    public func presentActiveHUD(
        aroundAppKitRect rect: CGRect,
        onScreen screen: NSScreen,
        label: String,
        isPreparing: Bool = false,
        requestedFormat: RecordingOutputFormat = .mp4,
        gifMaxDurationSeconds: Int = 30,
        onStop: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        dismissActiveHUD()

        activeHUDModel.elapsedSeconds = 0
        activeHUDModel.isPreparing = isPreparing
        activeHUDModel.requestedFormat = requestedFormat
        activeHUDModel.gifMaxDurationSeconds = max(5, gifMaxDurationSeconds)
        activeHUDModel.didFallBackToMP4 = false
        activeHUDModel.labelText = label
        activeHUDModel.onStop = onStop
        activeHUDModel.onCancel = onCancel

        // 1. Hollow recording frame (click-through, excluded from capture)
        let borderFrame = rect.insetBy(dx: -3, dy: -3)
        let borderWin = NonActivatingHUDPanel(contentRect: borderFrame, level: .screenSaver, ignoresMouseEvents: true)
        let borderView = ActiveRecordingBorderView(frame: NSRect(origin: .zero, size: borderFrame.size))
        borderWin.contentView = borderView
        borderWin.orderFrontRegardless()
        activeBorderPanel = borderWin

        // 2. Floating bottom stop bar (never steals focus, excluded from capture)
        let (host, fit) = HostedPanelContent.measure(ActiveRecordingBarView(model: activeHUDModel))
        let vis = screen.visibleFrame

        var x = rect.midX - fit.width / 2
        x = min(max(vis.minX + 10, x), vis.maxX - fit.width - 10)
        var y = rect.minY - fit.height - 12
        if y < vis.minY + 12 {
            let aboveY = rect.maxY + 12
            if aboveY + fit.height <= vis.maxY - 12 {
                y = aboveY
            } else {
                y = vis.minY + 24
            }
        }

        let hudFrame = NSRect(x: x, y: y, width: fit.width, height: fit.height)
        let hudWin = NonActivatingHUDPanel(contentRect: hudFrame, level: .screenSaver, ignoresMouseEvents: false)
        HostedPanelContent.attach(host, size: fit, to: hudWin)
        hudWin.orderFrontRegardless()
        activeHUDPanel = hudWin
    }

    public func updateActiveBorderRect(_ appKitRect: CGRect) {
        guard let borderPanel = activeBorderPanel else { return }
        let target = appKitRect.insetBy(dx: -3, dy: -3)
        if borderPanel.frame != target {
            borderPanel.setFrame(target, display: true)
        }
    }

    public func dismissSelection(restoreFocus: Bool = true) {
        shortcutManager?.unregisterSessionKeys()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        for panel in selectionPanels.values {
            panel.orderOut(nil)
            panel.close()
        }
        selectionPanels.removeAll()
        selectionViews.removeAll()

        if restoreFocus, let prev = previousFrontmostApp {
            previousFrontmostApp = nil
            prev.activate()
        } else if !restoreFocus {
            previousFrontmostApp = nil
        }
    }

    public func dismissActiveHUD() {
        activeBorderPanel?.orderOut(nil)
        activeBorderPanel?.close()
        activeBorderPanel = nil

        activeHUDPanel?.orderOut(nil)
        activeHUDPanel?.close()
        activeHUDPanel = nil
    }

    public func dismissAll(restoreFocus: Bool = true) {
        dismissSelection(restoreFocus: restoreFocus)
        dismissActiveHUD()
    }

    private func clearOtherScreens(except activeID: CGDirectDisplayID) {
        for (id, view) in selectionViews where id != activeID {
            view.resetSelection()
        }
        selectionPanels[activeID]?.makeKey()
    }
}

// MARK: - Selection Canvas

@MainActor
internal final class RecordingSelectionCanvasView: NSView {
    private enum Phase {
        case idle
        case selectingWindow(start: CGPoint)
        case draggingNew(start: CGPoint)
        case selected
        case moving(offset: CGPoint)
        case resizing(handle: Handle, anchor: CGRect)
    }

    private enum Handle: CaseIterable {
        case topLeft, topCenter, topRight
        case middleLeft, middleRight
        case bottomLeft, bottomCenter, bottomRight
    }

    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let primaryDisplayHeight: CGFloat
    let mode: RecordingOverlayController.Mode
    let barModel: PreRecordBarModel

    var onDidBeginInteraction: ((CGDirectDisplayID) -> Void)?
    var onWindowLocked: ((WindowInfo) -> Void)?
    var onStartRecording: ((RecordingSelectionTarget, RecordingQualityPreset, Bool, RecordingOutputFormat) -> Void)?
    var onCancel: (() -> Void)?

    private var phase: Phase = .idle
    private var selectionRect: CGRect = .zero
    private var lockedWindow: WindowInfo?
    private var hoveredWindow: WindowInfo?
    private var cachedWindows: [WindowInfo]
    private var lastWindowPollTime: TimeInterval = 0
    private var lastWindowRefreshTime: TimeInterval
    private var trackingArea: NSTrackingArea?
    private var lastCursorToolbarFrame: CGRect = .null
    private var barHostingView: NSHostingView<PreRecordControlBarView>?
    private var barSize: CGSize = .zero

    private let scrimLayer = CAShapeLayer()
    private let hoverFillLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private let topPromptBadge = OverlayPillBadgeView(style: .prompt)
    private let selectionLabelBadge = OverlayPillBadgeView(style: .label)

    var hasSelection: Bool {
        selectionRect.width >= 16 && selectionRect.height >= 16
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var barViewForTesting: NSView? { barHostingView }
    var hoveredWindowForTesting: WindowInfo? { hoveredWindow }
    var selectionRectForTesting: CGRect { selectionRect }
    var topPromptBadgeFrameForTesting: CGRect { topPromptBadge.frame }
    var selectionLabelTextForTesting: String { selectionLabelBadge.textForTesting }

    func applySelectionForTesting(_ rect: CGRect) {
        selectionRect = rect.intersection(bounds)
        commitReady()
    }

    init(
        frame: NSRect,
        screen: NSScreen,
        displayID: CGDirectDisplayID,
        primaryDisplayHeight: CGFloat,
        mode: RecordingOverlayController.Mode,
        barModel: PreRecordBarModel,
        initialWindows: [WindowInfo] = []
    ) {
        self.screen = screen
        self.displayID = displayID
        self.primaryDisplayHeight = primaryDisplayHeight
        self.mode = mode
        self.barModel = barModel
        self.cachedWindows = initialWindows
        self.lastWindowRefreshTime = ProcessInfo.processInfo.systemUptime
        super.init(frame: frame)
        wantsLayer = true
        // Clear above WindowServer's click-through alpha threshold so events inside cutouts still hit this canvas.
        layer?.backgroundColor = NSColor(white: 0, alpha: 0.01).cgColor

        setupOverlayLayersAndBadges()

        barModel.onStartRecording = nil
        if mode == .window {
            let mouseLoc = NSEvent.mouseLocation
            if screen.frame.contains(mouseLoc) {
                hoveredWindow = WindowSnapshotService.hitTest(appKitPoint: mouseLoc, windows: cachedWindows)
            }
        }
        updateOverlayVisuals()
    }

    private func setupOverlayLayersAndBadges() {
        let disabledActions: [String: CAAction] = [
            "path": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull(),
            "hidden": NSNull(),
            "lineWidth": NSNull(),
        ]

        scrimLayer.actions = disabledActions
        scrimLayer.fillRule = .evenOdd
        scrimLayer.fillColor = DarkroomTheme.nsRecordingScrim.cgColor
        scrimLayer.zPosition = 0

        hoverFillLayer.actions = disabledActions
        hoverFillLayer.fillColor = DarkroomTheme.nsSemanticDanger.withAlphaComponent(0.08).cgColor
        hoverFillLayer.zPosition = 0.5

        borderLayer.actions = disabledActions
        borderLayer.fillColor = nil
        borderLayer.strokeColor = DarkroomTheme.nsSemanticDanger.cgColor
        borderLayer.lineWidth = 1.8
        borderLayer.zPosition = 1

        handlesLayer.actions = disabledActions
        handlesLayer.fillColor = DarkroomTheme.nsAccentAmber.cgColor
        handlesLayer.strokeColor = DarkroomTheme.nsBgCanvas.cgColor
        handlesLayer.lineWidth = 1.0
        handlesLayer.zPosition = 2

        layer?.addSublayer(scrimLayer)
        layer?.addSublayer(hoverFillLayer)
        layer?.addSublayer(borderLayer)
        layer?.addSublayer(handlesLayer)

        topPromptBadge.wantsLayer = true
        topPromptBadge.layer?.zPosition = 6
        selectionLabelBadge.wantsLayer = true
        selectionLabelBadge.layer?.zPosition = 5
        selectionLabelBadge.isHidden = true
        addSubview(topPromptBadge)
        addSubview(selectionLabelBadge)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateOverlayVisuals()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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
        for region in plannedCursorRegions() {
            addCursorRect(region.rect, cursor: region.cursor.nsCursor)
        }
    }

    private var visibleBarFrame: CGRect? {
        guard let host = barHostingView, !host.isHidden else { return nil }
        return host.frame
    }

    func plannedCursorRegions() -> [(rect: CGRect, cursor: OverlayCursorKind)] {
        CursorRegionPlanner.regions(bounds: bounds, toolbarFrame: visibleBarFrame)
    }

    private func syncCursorRectsIfNeeded() {
        let current = visibleBarFrame ?? .null
        guard current != lastCursorToolbarFrame else { return }
        lastCursorToolbarFrame = current
        window?.invalidateCursorRects(for: self)
    }

    func resetSelection() {
        phase = .idle
        selectionRect = .zero
        lockedWindow = nil
        hoveredWindow = nil
        barHostingView?.isHidden = true
        updateOverlayVisuals()
    }

    func triggerStartIfReady() {
        guard hasSelection else { return }
        if mode == .window {
            guard let win = lockedWindow else { return }
            onStartRecording?(
                .window(windowInfo: win, screen: screen),
                barModel.qualityPreset,
                barModel.capturesSystemAudio,
                barModel.outputFormat
            )
        } else {
            let appKitGlobal = CGRect(
                x: screen.frame.origin.x + selectionRect.origin.x,
                y: screen.frame.origin.y + selectionRect.origin.y,
                width: selectionRect.width,
                height: selectionRect.height
            )
            let cgRect = CoordinateConverter.appKitToCG(appKitGlobal, primaryDisplayHeight: primaryDisplayHeight)
            onStartRecording?(
                .region(appKitRect: appKitGlobal, cgRect: cgRect, screen: screen),
                barModel.qualityPreset,
                barModel.capturesSystemAudio,
                barModel.outputFormat
            )
        }
    }

    private func updateOverlayVisuals() {
        syncCursorRectsIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        scrimLayer.frame = bounds
        hoverFillLayer.frame = bounds
        borderLayer.frame = bounds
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

        let scrimPath = CGMutablePath()
        scrimPath.addRect(bounds)
        if let cutout = cutoutRect, !cutout.isNull, !cutout.isEmpty {
            scrimPath.addRect(cutout)
        }
        scrimLayer.path = scrimPath

        let isWindowHover: Bool = {
            if case .idle = phase, mode == .window, hoveredWindow != nil { return true }
            return false
        }()

        let showTopPrompt: Bool = {
            guard case .idle = phase else { return false }
            if mode == .window { return true }
            return cutoutRect == nil || cutoutRect!.isNull || cutoutRect!.isEmpty
        }()

        if showTopPrompt {
            let hint = mode == .window
                ? L10n.tr("recording.prompt.window")
                : L10n.tr("recording.prompt.region")
            let promptSize = topPromptBadge.update(text: hint)
            let topSystemInset = max(screen.safeAreaInsets.top, max(0, screen.frame.maxY - screen.visibleFrame.maxY))
            let topMargin = max(20, topSystemInset + 14)
            topPromptBadge.frame = CGRect(
                x: bounds.midX - promptSize.width / 2,
                y: max(12, bounds.height - topMargin - promptSize.height),
                width: promptSize.width,
                height: promptSize.height
            )
            topPromptBadge.isHidden = false
        } else {
            topPromptBadge.isHidden = true
        }

        if let cutout = cutoutRect, !cutout.isNull, !cutout.isEmpty {
            hoverFillLayer.path = isWindowHover ? CGPath(rect: cutout, transform: nil) : nil
            borderLayer.lineWidth = isWindowHover ? 2.5 : 1.8
            let strokeInset: CGFloat = isWindowHover ? -1.25 : -0.9
            borderLayer.path = CGPath(rect: cutout.insetBy(dx: strokeInset, dy: strokeInset), transform: nil)

            if case .selected = phase, lockedWindow == nil {
                let hPath = CGMutablePath()
                for handle in Handle.allCases {
                    let pt = handlePoint(handle, in: cutout)
                    hPath.addRect(CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7))
                }
                handlesLayer.path = hPath
            } else {
                handlesLayer.path = nil
            }

            let label: String
            if let win = lockedWindow, !win.ownerName.isEmpty {
                label = L10n.tr("recording.badge.window", win.ownerName, Int(cutout.width), Int(cutout.height))
            } else if isWindowHover, let win = hoveredWindow, !win.ownerName.isEmpty {
                label = L10n.tr("recording.badge.window", win.ownerName, Int(cutout.width), Int(cutout.height))
            } else {
                label = L10n.tr("recording.badge.region", Int(cutout.width), Int(cutout.height))
            }
            let badgeSize = selectionLabelBadge.update(text: label)
            var y = cutout.maxY + 7
            if y + badgeSize.height + 1 > bounds.height - 6 {
                y = max(6, cutout.maxY - badgeSize.height - 7)
            }
            let x = min(max(6, cutout.minX), max(6, bounds.width - badgeSize.width - 8))
            selectionLabelBadge.frame = CGRect(x: x, y: y, width: badgeSize.width, height: badgeSize.height)
            selectionLabelBadge.isHidden = false
        } else {
            hoverFillLayer.path = nil
            borderLayer.path = nil
            handlesLayer.path = nil
            selectionLabelBadge.isHidden = true
        }
    }

    // MARK: - Mouse Events

    func updateHover(atGlobalPoint globalPoint: CGPoint) {
        guard mode == .window, case .idle = phase else { return }
        let local = CGPoint(
            x: globalPoint.x - screen.frame.origin.x,
            y: globalPoint.y - screen.frame.origin.y
        )
        guard bounds.contains(local) else {
            clearHoverIfIdle()
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastWindowPollTime >= 0.016 else { return }
        lastWindowPollTime = now

        if now - lastWindowRefreshTime >= 0.6 {
            lastWindowRefreshTime = now
            cachedWindows = WindowSnapshotService.captureOnScreenWindows(primaryDisplayHeight: primaryDisplayHeight)
        }

        let hit = WindowSnapshotService.hitTest(appKitPoint: globalPoint, windows: cachedWindows)
        if hit != hoveredWindow {
            hoveredWindow = hit
            updateOverlayVisuals()
        }
    }

    func clearHoverIfIdle() {
        guard case .idle = phase else { return }
        lastWindowPollTime = 0
        if hoveredWindow != nil {
            hoveredWindow = nil
            updateOverlayVisuals()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        applyCursor(atGlobalPoint: NSEvent.mouseLocation)
        updateHover(atGlobalPoint: NSEvent.mouseLocation)
    }

    /// Explicitly sets the region cursor (crosshair, or arrow over the pre-record bar).
    func applyCursor(atGlobalPoint globalPoint: CGPoint) {
        let local = CGPoint(x: globalPoint.x - screen.frame.origin.x, y: globalPoint.y - screen.frame.origin.y)
        guard bounds.contains(local),
              let kind = CursorRegionPlanner.cursor(at: local, in: plannedCursorRegions()) else {
            return
        }
        if NSCursor.current != kind.nsCursor {
            kind.nsCursor.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        clearHoverIfIdle()
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        onDidBeginInteraction?(displayID)

        if let host = barHostingView, !host.isHidden, host.frame.insetBy(dx: -4, dy: -4).contains(local) {
            return
        }

        if mode == .window {
            if case .selected = phase {
                resetSelection()
            }
            phase = .selectingWindow(start: local)
            barHostingView?.isHidden = true
            updateOverlayVisuals()
            return
        }

        if case .selected = phase {
            if lockedWindow == nil, let handle = hitTestHandle(at: local) {
                phase = .resizing(handle: handle, anchor: selectionRect)
                barHostingView?.isHidden = true
                return
            }
            if lockedWindow == nil, selectionRect.contains(local) {
                phase = .moving(offset: CGPoint(x: local.x - selectionRect.minX, y: local.y - selectionRect.minY))
                barHostingView?.isHidden = true
                return
            }
            resetSelection()
        }

        hoveredWindow = nil
        phase = .draggingNew(start: local)
        selectionRect = CGRect(origin: local, size: .zero)
        barHostingView?.isHidden = true
        updateOverlayVisuals()
    }

    override func mouseDragged(with event: NSEvent) {
        let local = clamped(convert(event.locationInWindow, from: nil))
        switch phase {
        case let .draggingNew(start):
            lockedWindow = nil
            selectionRect = CGRect(
                x: min(start.x, local.x),
                y: min(start.y, local.y),
                width: abs(local.x - start.x),
                height: abs(local.y - start.y)
            ).intersection(bounds)
            updateOverlayVisuals()

        case let .moving(offset):
            var origin = CGPoint(x: local.x - offset.x, y: local.y - offset.y)
            origin.x = min(max(0, origin.x), max(0, bounds.width - selectionRect.width))
            origin.y = min(max(0, origin.y), max(0, bounds.height - selectionRect.height))
            selectionRect.origin = origin
            updateOverlayVisuals()

        case let .resizing(handle, anchor):
            selectionRect = resizedRect(anchor: anchor, handle: handle, to: local)
            updateOverlayVisuals()

        default:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch phase {
        case let .selectingWindow(start):
            let end = clamped(convert(event.locationInWindow, from: nil))
            let dist = hypot(end.x - start.x, end.y - start.y)
            if dist < 8 {
                let globalClickPt = CGPoint(
                    x: screen.frame.origin.x + end.x,
                    y: screen.frame.origin.y + end.y
                )
                let targetWin: WindowInfo? = {
                    if let hovered = hoveredWindow, hovered.appKitFrame.contains(globalClickPt) {
                        return hovered
                    }
                    return WindowSnapshotService.hitTest(appKitPoint: globalClickPt, windows: cachedWindows)
                }()
                if let win = targetWin {
                    let winLocal = localRect(fromAppKitGlobal: win.appKitFrame).intersection(bounds)
                    if !winLocal.isNull && winLocal.width >= 16 && winLocal.height >= 16 {
                        hoveredWindow = win
                        lockedWindow = win
                        selectionRect = winLocal
                        commitReady()
                        onWindowLocked?(win)
                        return
                    }
                }
            }
            resetSelection()

        case .draggingNew:
            if selectionRect.width >= 16 && selectionRect.height >= 16 {
                commitReady()
            } else {
                resetSelection()
            }

        case .moving, .resizing:
            commitReady()

        default:
            break
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if let host = barHostingView, !host.isHidden, host.frame.insetBy(dx: -4, dy: -4).contains(local) {
            return host.hitTest(local) ?? self
        }
        return self
    }

    private func ensureControlBar() -> NSHostingView<PreRecordControlBarView> {
        if let existing = barHostingView {
            return existing
        }
        let (host, size) = HostedPanelContent.measure(
            PreRecordControlBarView(
                model: barModel,
                onStart: { [weak self] in self?.triggerStartIfReady() },
                onCancel: { [weak self] in self?.onCancel?() }
            )
        )
        host.isHidden = true
        host.wantsLayer = true
        host.layer?.zPosition = 10
        addSubview(host)
        barHostingView = host
        barSize = size
        return host
    }

    private func commitReady() {
        phase = .selected
        barModel.dimensionsText = "\(Int(selectionRect.width)) × \(Int(selectionRect.height))"
        let host = ensureControlBar()
        layoutControlBar(host: host)
        host.isHidden = false
        updateOverlayVisuals()
    }

    private func layoutControlBar(host: NSHostingView<PreRecordControlBarView>) {
        let fit = barSize
        var x = selectionRect.midX - fit.width / 2
        x = min(max(8, x), max(8, bounds.width - fit.width - 8))

        var y = selectionRect.minY - fit.height - 10
        if y < 14 {
            let aboveY = selectionRect.maxY + 10
            if aboveY + fit.height <= bounds.height - 14 {
                y = aboveY
            } else {
                y = max(18, selectionRect.minY + 16)
            }
        }
        host.frame = CGRect(origin: CGPoint(x: x, y: y), size: fit)
    }

    private func localRect(fromAppKitGlobal rect: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x - screen.frame.origin.x,
            y: rect.origin.y - screen.frame.origin.y,
            width: rect.width,
            height: rect.height
        )
    }

    private func clamped(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
    }

    private func handlePoint(_ h: Handle, in rect: CGRect) -> CGPoint {
        switch h {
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

    private func hitTestHandle(at pt: CGPoint) -> Handle? {
        for h in Handle.allCases {
            let hp = handlePoint(h, in: selectionRect)
            if abs(pt.x - hp.x) <= 7 && abs(pt.y - hp.y) <= 7 {
                return h
            }
        }
        return nil
    }

    private func resizedRect(anchor: CGRect, handle: Handle, to pt: CGPoint) -> CGRect {
        var minX = anchor.minX
        var maxX = anchor.maxX
        var minY = anchor.minY
        var maxY = anchor.maxY

        switch handle {
        case .topLeft: minX = min(pt.x, maxX - 24); maxY = max(pt.y, minY + 24)
        case .topCenter: maxY = max(pt.y, minY + 24)
        case .topRight: maxX = max(pt.x, minX + 24); maxY = max(pt.y, minY + 24)
        case .middleLeft: minX = min(pt.x, maxX - 24)
        case .middleRight: maxX = max(pt.x, minX + 24)
        case .bottomLeft: minX = min(pt.x, maxX - 24); minY = min(pt.y, maxY - 24)
        case .bottomCenter: minY = min(pt.y, maxY - 24)
        case .bottomRight: maxX = max(pt.x, minX + 24); minY = min(pt.y, maxY - 24)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(bounds)
    }
}

// MARK: - Pre-Record & Active Recording Views

private struct PreRecordControlBarView: View {
    @Bindable var model: PreRecordBarModel
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onStart) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 7, height: 7)
                    Text(L10n.tr("recording.prebar.start"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                        .fill(DarkroomTheme.semanticDanger)
                )
            }
            .buttonStyle(.plain)

            HairlineDivider(.vertical, length: 18)

            // Output Format Switcher (MP4 | GIF)
            HStack(spacing: 3) {
                ForEach(RecordingOutputFormat.allCases) { format in
                    let selected = model.outputFormat == format
                    Button {
                        model.outputFormat = format
                    } label: {
                        Text(format.title)
                            .font(DarkroomTheme.monoFont(size: 11, weight: selected ? .bold : .medium))
                            .foregroundStyle(selected ? DarkroomTheme.accentAmber : DarkroomTheme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(selected ? DarkroomTheme.accentAmberSoft : .clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(selected ? DarkroomTheme.accentAmber.opacity(0.6) : .clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .darkroomTooltip(format.detailLabel)
                }
            }

            HairlineDivider(.vertical, length: 18)

            // Quality Preset Selector
            HStack(spacing: 3) {
                ForEach(RecordingQualityPreset.allCases) { preset in
                    let selected = model.qualityPreset == preset
                    Button {
                        model.qualityPreset = preset
                    } label: {
                        Text(preset.title)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? DarkroomTheme.accentAmber : DarkroomTheme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(selected ? DarkroomTheme.accentAmberSoft : .clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(selected ? DarkroomTheme.accentAmber.opacity(0.6) : .clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .darkroomTooltip(preset.detailLabel)
                }
            }

            Group {
                if model.outputFormat == .mp4 {
                    Toggle(isOn: $model.capturesSystemAudio) {
                        HStack(spacing: 4) {
                            Image(systemName: model.capturesSystemAudio ? "speaker.wave.2.fill" : "speaker.slash")
                                .font(.system(size: 11))
                                .frame(width: 14)
                            Text(L10n.tr("recording.prebar.systemAudio"))
                                .font(.system(size: 11.5))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(model.capturesSystemAudio ? DarkroomTheme.textPrimary : DarkroomTheme.textSecondary)
                    }
                    .toggleStyle(.button)
                    .buttonStyle(.plain)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(model.capturesSystemAudio ? DarkroomTheme.surfaceRaised : .clear)
                    )
                } else {
                    Text(L10n.tr("recording.prebar.gifLimit", model.gifMaxDurationSeconds))
                        .font(DarkroomTheme.monoFont(size: 11, weight: .medium))
                        .foregroundStyle(DarkroomTheme.textMuted)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(DarkroomTheme.surfaceRaised.opacity(0.7))
                        )
                        .darkroomTooltip(L10n.tr("recording.prebar.gifLimitTooltip", model.gifMaxDurationSeconds))
                }
            }
            .frame(minWidth: 114, alignment: .center)

            HairlineDivider(.vertical, length: 18)

            DarkroomToolbarIconButton(
                systemName: "xmark",
                tooltip: L10n.tr("recording.prebar.cancelTooltip"),
                tint: DarkroomTheme.semanticDanger,
                size: 26,
                action: onCancel
            )
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
        .fixedSize()
    }
}

private final class OverlayPillBadgeView: NSView {
    enum Style {
        case prompt
        case label
    }

    private let style: Style
    private var text: String = ""
    private var cachedSize: CGSize = .zero
    var textForTesting: String { text }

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
        let padH: CGFloat = style == .prompt ? 24 : 16
        let padV: CGFloat = style == .prompt ? 12 : 7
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
        let bgAlpha: CGFloat = style == .prompt ? 0.94 : 0.95
        ctx.setFillColor(DarkroomTheme.nsSurfacePanel.withAlphaComponent(bgAlpha).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(DarkroomTheme.nsBorderHairline.cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(path)
        ctx.strokePath()

        let attr = NSAttributedString(string: text, attributes: textAttributes)
        let insetX: CGFloat = style == .prompt ? 12 : 8
        let insetY: CGFloat = style == .prompt ? 6 : 3.5
        attr.draw(at: NSPoint(x: insetX, y: insetY))
    }
}

private final class ActiveRecordingBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
        ctx.setStrokeColor(DarkroomTheme.nsSemanticDanger.withAlphaComponent(0.92).cgColor)
        ctx.setLineWidth(2.0)
        ctx.stroke(rect)
    }
}

private struct ActiveRecordingBarView: View {
    var model: ActiveRecordingHUDModel

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(model.isPreparing ? DarkroomTheme.accentAmber : DarkroomTheme.semanticDanger)
                    .frame(width: 8, height: 8)
                Text(model.statusClockText)
                    .font(DarkroomTheme.monoFont(size: 12.5, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.textPrimary)
                    .frame(minWidth: model.requestedFormat == .gif ? 76 : 48, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Text(model.labelText)
                .font(.system(size: 11.5))
                .foregroundStyle(DarkroomTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 180, alignment: .leading)

            Text(L10n.tr("recording.hud.keysHint"))
                .font(DarkroomTheme.monoFont(size: 10.5, weight: .medium))
                .foregroundStyle(DarkroomTheme.textMuted)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(DarkroomTheme.surfaceRaised)
                )

            DarkroomToolbarIconButton(
                systemName: "xmark",
                tooltip: L10n.tr("recording.hud.cancelTooltip"),
                tint: DarkroomTheme.semanticDanger,
                size: 26
            ) {
                model.onCancel?()
            }

            Button {
                model.onStop?()
            } label: {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.white)
                        .frame(width: 8, height: 8)
                    Text(L10n.tr("recording.hud.stop"))
                        .font(.system(size: 12, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                        .fill(DarkroomTheme.semanticConfirm)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
        .fixedSize()
    }
}
