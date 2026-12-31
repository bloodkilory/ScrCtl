import AppKit
import CoreGraphics
import Observation
import SwiftUI

public enum SignatureInputMode: String, CaseIterable, Identifiable, Sendable {
    case trackpad
    case mouse

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .trackpad: return L10n.tr("sig.mode.trackpad")
        case .mouse: return L10n.tr("sig.mode.mouse")
        }
    }
}

@MainActor
@Observable
public final class TrackpadSignatureCreatorState {
    public var inputMode: SignatureInputMode = .trackpad
    public var isCapturingTrackpad: Bool = false
    public var isHoverAiming: Bool = false
    public var strokeCount: Int = 0
    public var hasContent: Bool = false
    public var canSave: Bool { hasContent }
}

/// Lightweight snapshot of a single indirect trackpad touch used by the pure state machine
/// inside `TrackpadSignatureCaptureView` (enabling deterministic unit tests without hardware).
internal struct TrackpadTouchSnapshot: Equatable {
    let id: AnyHashable
    let phase: NSTouch.Phase
    let normalizedPosition: CGPoint
    let deviceSize: CGSize
    let isResting: Bool

    init(
        id: AnyHashable,
        phase: NSTouch.Phase,
        normalizedPosition: CGPoint,
        deviceSize: CGSize = TrackpadSignatureCaptureView.defaultTrackpadDeviceSize,
        isResting: Bool = false
    ) {
        self.id = id
        self.phase = phase
        self.normalizedPosition = normalizedPosition
        self.deviceSize = deviceSize
        self.isResting = isResting
    }
}

/// Floating Darkroom panel for creating handwritten signatures directly from macOS trackpad finger slides
/// (1:1 absolute trackpad surface mapping, Tap-to-Click immune, multi-stroke friendly for Chinese characters,
/// with optional Shift hover-aim precision continuation and mouse-drag fallback).
@MainActor
public final class TrackpadSignaturePanelController: NSObject, NSWindowDelegate {
    private var panel: SignatureCreatorPanel?
    private weak var captureView: TrackpadSignatureCaptureView?
    private var keyMonitor: Any?
    private var captureInputMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?
    private let state = TrackpadSignatureCreatorState()

    private var onComplete: ((SavedSignature) -> Void)?
    private var onCancel: (() -> Void)?

    public var isPresented: Bool { panel != nil }
    internal var panelForTesting: NSPanel? { panel }
    internal var captureViewForTesting: TrackpadSignatureCaptureView? { captureView }
    internal var stateForTesting: TrackpadSignatureCreatorState { state }

    public override init() {
        super.init()
    }

    public func present(
        relativeTo anchorWindow: NSWindow? = nil,
        level: NSWindow.Level = .floating,
        onComplete: @escaping (SavedSignature) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        dismiss(notifyCancel: false)

        self.onComplete = onComplete
        self.onCancel = onCancel
        state.inputMode = .trackpad
        state.isCapturingTrackpad = false
        state.isHoverAiming = false
        state.strokeCount = 0
        state.hasContent = false

        let panelSize = NSSize(width: 516, height: 416)
        let origin = computeOrigin(size: panelSize, relativeTo: anchorWindow)
        let frame = NSRect(origin: origin, size: panelSize)

        let win = SignatureCreatorPanel(contentRect: frame, level: level)
        win.delegate = self

        let rootView = TrackpadSignatureCreatorView(
            state: state,
            onCaptureViewReady: { [weak self] view in
                guard let self else { return }
                self.captureView = view
                view.onCaptureActiveChanged = { [weak self] active in
                    self?.setCaptureInputMonitorActive(active)
                }
            },
            onUndoStroke: { [weak self] in
                self?.captureView?.undoLastStroke()
            },
            onClear: { [weak self] in
                self?.captureView?.clearAll()
            },
            onCancel: { [weak self] in
                self?.dismiss(notifyCancel: true)
            },
            onSave: { [weak self] in
                self?.commitAndClose()
            },
            onToggleCaptureMode: { [weak self] mode in
                self?.state.inputMode = mode
                self?.captureView?.inputMode = mode
            }
        )

        HostedPanelContent.install(rootView, in: win, fixedSize: panelSize)
        // Ensure the entire panel root opts in to indirect trackpad touches (including resting
        // edge touches) so AppKit always generates `.gesture` touch events while this panel is key.
        win.contentView?.allowedTouchTypes = [.indirect]
        win.contentView?.wantsRestingTouches = true

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.captureView?.stopTrackpadCapture()
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, let win = self.panel, win.isKeyWindow else { return event }
            if event.type == .flagsChanged {
                self.captureView?.handleModifierFlagsChanged(event.modifierFlags, timestamp: event.timestamp)
                return event
            }
            return self.handleKeyDown(event) ? nil : event
        }

        panel = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    public func dismiss(notifyCancel: Bool = false) {
        captureView?.stopTrackpadCapture()
        setCaptureInputMonitorActive(false)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let resignActiveObserver {
            NotificationCenter.default.removeObserver(resignActiveObserver)
            self.resignActiveObserver = nil
        }
        let closing = panel
        panel = nil
        captureView = nil
        closing?.delegate = nil
        closing?.orderOut(nil)
        closing?.close()

        let cancelCB = onCancel
        onComplete = nil
        onCancel = nil
        if notifyCancel {
            cancelCB?()
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        captureView?.stopTrackpadCapture()
    }

    public func windowWillClose(_ notification: Notification) {
        captureView?.stopTrackpadCapture()
    }

    private func setCaptureInputMonitorActive(_ active: Bool) {
        panel?.isMovableByWindowBackground = !active
        if active {
            guard captureInputMonitor == nil else { return }
            let mask: NSEvent.EventTypeMask = [
                .gesture,
                .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                .otherMouseDown, .otherMouseUp, .otherMouseDragged,
                .mouseMoved, .scrollWheel, .pressure,
                .magnify, .swipe, .rotate, .smartMagnify,
            ]
            captureInputMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                guard let self, let win = self.panel, win.isKeyWindow, self.state.isCapturingTrackpad else {
                    return event
                }
                if event.type == .gesture {
                    self.captureView?.handleTrackpadGestureEvent(event)
                    // Consume after single dispatch so touches are never dropped by cursor hit-testing
                    // and never processed a second time by NSView responder methods.
                    return nil
                }
                // Swallow Tap-to-Click (Clicking=1), Force Touch firm presses, stray drags, and
                // scroll/gesture events so nothing interrupts multi-stroke Chinese signing.
                return nil
            }
        } else if let monitor = captureInputMonitor {
            NSEvent.removeMonitor(monitor)
            captureInputMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased()

        // Cmd+Z undoes the last stroke; Delete / Backspace clears all strokes while staying in capture
        if flags == .command && chars == "z" {
            captureView?.undoLastStroke()
            return true
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            captureView?.clearAll()
            return true
        }
        // Cmd+W or Cmd+. always cancels without saving
        if flags == .command && (chars == "w" || chars == ".") {
            dismiss(notifyCancel: true)
            return true
        }

        // Escape:
        // - In Trackpad mode with strokes: directly stops capture and saves signature so user never
        //   needs to move their finger on the trackpad toward a button (which would ruin the strokes).
        // - Without strokes (or in Mouse mode): cancels and closes panel.
        if event.keyCode == 53 {
            if state.inputMode == .trackpad && state.canSave {
                commitAndClose()
            } else {
                dismiss(notifyCancel: true)
            }
            return true
        }

        // Return / Enter: directly saves signature when content exists (both Trackpad & Mouse modes)
        if event.keyCode == 36 || event.keyCode == 76 {
            if state.canSave {
                commitAndClose()
            } else if state.isCapturingTrackpad {
                captureView?.stopTrackpadCapture()
            }
            return true
        }

        // Space: pauses trackpad capture without saving so cursor can freely click Clear / Cancel / Mode
        if event.keyCode == 49 {
            if state.isCapturingTrackpad {
                captureView?.stopTrackpadCapture()
                return true
            }
        }

        return false
    }

    internal func handleKeyDownForTesting(_ event: NSEvent) -> Bool {
        handleKeyDown(event)
    }

    private func commitAndClose() {
        captureView?.stopTrackpadCapture()
        guard let sig = captureView?.buildSavedSignature() else { return }
        let cb = onComplete
        dismiss(notifyCancel: false)
        cb?(sig)
    }

    private func computeOrigin(size: NSSize, relativeTo anchorWindow: NSWindow?) -> NSPoint {
        let screen = anchorWindow?.screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)

        let center: NSPoint
        if let anchor = anchorWindow {
            center = NSPoint(x: anchor.frame.midX, y: anchor.frame.midY)
        } else {
            center = NSPoint(x: vis.midX, y: vis.midY)
        }

        let x = min(max(vis.minX + 16, center.x - size.width / 2), vis.maxX - size.width - 16)
        let y = min(max(vis.minY + 16, center.y - size.height / 2), vis.maxY - size.height - 16)
        return NSPoint(x: x.rounded(), y: y.rounded())
    }
}

private final class SignatureCreatorPanel: NSPanel {
    init(contentRect: NSRect, level: NSWindow.Level) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - SwiftUI Chrome Hosting AppKit Capture Surface

private struct TrackpadSignatureCreatorView: View {
    @Bindable var state: TrackpadSignatureCreatorState
    let onCaptureViewReady: (TrackpadSignatureCaptureView) -> Void
    let onUndoStroke: () -> Void
    let onClear: () -> Void
    let onCancel: () -> Void
    let onSave: () -> Void
    let onToggleCaptureMode: (SignatureInputMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "signature")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.accentAmber)
                Text(L10n.tr("sig.panel.title"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.textPrimary)

                Spacer()

                // Trackpad / Mouse mode segmented pill
                HStack(spacing: 2) {
                    ForEach(SignatureInputMode.allCases) { mode in
                        let selected = state.inputMode == mode
                        Button {
                            onToggleCaptureMode(mode)
                        } label: {
                            Text(mode.title)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? DarkroomTheme.accentAmber : DarkroomTheme.textSecondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                                        .fill(selected ? DarkroomTheme.accentAmberSoft : .clear)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                        .fill(DarkroomTheme.bgCanvas)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                        .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
                )
            }

            // Paper signature capture pad (matches physical MacBook trackpad ~1.6:1 proportions)
            ZStack {
                TrackpadSignaturePadRepresentable(
                    state: state,
                    onViewReady: onCaptureViewReady
                )

                // Non-blocking status & empty-state overlay inside pad
                VStack {
                    HStack {
                        if state.isCapturingTrackpad {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color(hex: 0x141312))
                                    .frame(width: 6, height: 6)
                                Text(state.isHoverAiming
                                    ? L10n.tr("sig.status.aiming")
                                    : L10n.tr("sig.status.capturing"))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0x141312))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: DarkroomTheme.badgeRadius, style: .continuous)
                                    .fill(DarkroomTheme.accentAmber.opacity(0.94))
                            )
                        } else if !state.hasContent {
                            Spacer()
                        }
                        Spacer()
                        if state.strokeCount > 0 {
                            Text(L10n.tr("sig.strokeCount", state.strokeCount))
                                .font(DarkroomTheme.monoFont(size: 10.5, weight: .medium))
                                .foregroundStyle(Color(hex: 0x57524C))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: DarkroomTheme.badgeRadius, style: .continuous)
                                        .fill(Color.black.opacity(0.06))
                                )
                        }
                    }
                    .padding(8)

                    Spacer()

                    if !state.isCapturingTrackpad && !state.hasContent {
                        VStack(spacing: 6) {
                            Image(systemName: state.inputMode == .trackpad ? "hand.draw" : "pencil.and.outline")
                                .font(.system(size: 22, weight: .regular))
                                .foregroundStyle(Color(hex: 0x8A8379))
                            Text(state.inputMode == .trackpad ? L10n.tr("sig.empty.trackpad") : L10n.tr("sig.empty.mouse"))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color(hex: 0x57524C))
                            if state.inputMode == .trackpad {
                                Text(L10n.tr("sig.empty.trackpadSub"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color(hex: 0x8A8379))
                            }
                        }
                        Spacer()
                    }
                }
                .allowsHitTesting(false)
            }
            .frame(height: 256)
            .clipShape(RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                    .strokeBorder(
                        state.isCapturingTrackpad ? DarkroomTheme.accentAmber : DarkroomTheme.borderHairline,
                        lineWidth: state.isCapturingTrackpad ? 2.0 : 1.0
                    )
            )

            // Guidance strip
            Text(footerHint)
                .font(.system(size: 11))
                .foregroundStyle(DarkroomTheme.textSecondary)
                .lineLimit(1)

            // Action row
            HStack(spacing: 8) {
                DarkroomSecondaryButton(
                    L10n.tr("sig.action.undo"),
                    systemImage: "arrow.uturn.backward",
                    tint: state.hasContent ? DarkroomTheme.textPrimary : DarkroomTheme.textMuted,
                    action: onUndoStroke
                )
                .disabled(!state.hasContent)

                DarkroomSecondaryButton(
                    L10n.tr("sig.action.clear"),
                    systemImage: "trash",
                    tint: state.hasContent ? DarkroomTheme.textPrimary : DarkroomTheme.textMuted,
                    action: onClear
                )
                .disabled(!state.hasContent)

                Spacer()

                DarkroomSecondaryButton(L10n.tr("sig.action.cancel"), action: onCancel)

                if state.inputMode == .trackpad {
                    // Trackpad mode intentionally uses keyboard-only confirmation (Enter / Esc)
                    // so moving a finger on the trackpad toward a Save button never corrupts the strokes.
                    HStack(spacing: 5) {
                        Text("Enter / Esc")
                            .font(DarkroomTheme.monoFont(size: 11, weight: .semibold))
                            .foregroundStyle(state.canSave ? Color(hex: 0x141312) : DarkroomTheme.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(state.canSave ? Color.black.opacity(0.14) : DarkroomTheme.bgCanvas)
                            )
                        Text(L10n.tr("sig.action.save"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(state.canSave ? Color(hex: 0x141312) : DarkroomTheme.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                            .fill(state.canSave ? DarkroomTheme.accentAmber : DarkroomTheme.surfaceRaised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                            .strokeBorder(state.canSave ? .clear : DarkroomTheme.borderHairline, lineWidth: 1)
                    )
                } else {
                    DarkroomPrimaryButton(
                        L10n.tr("sig.action.save"),
                        systemImage: "checkmark",
                        accent: DarkroomTheme.accentAmber,
                        isEnabled: state.canSave,
                        action: onSave
                    )
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius + 2, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius + 2, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
    }

    private var footerHint: String {
        if state.inputMode == .trackpad {
            if state.isCapturingTrackpad {
                return L10n.tr("sig.footer.capturing")
            }
            return state.hasContent
                ? L10n.tr("sig.footer.hasContent")
                : L10n.tr("sig.footer.idle")
        }
        return L10n.tr("sig.footer.mouse")
    }
}

private struct TrackpadSignaturePadRepresentable: NSViewRepresentable {
    let state: TrackpadSignatureCreatorState
    let onViewReady: (TrackpadSignatureCaptureView) -> Void

    func makeNSView(context: Context) -> TrackpadSignatureCaptureView {
        let view = TrackpadSignatureCaptureView(frame: .zero)
        view.onStateChanged = { isCapturing, isHoverAiming, count, hasContent in
            state.isCapturingTrackpad = isCapturing
            state.isHoverAiming = isHoverAiming
            state.strokeCount = count
            state.hasContent = hasContent
        }
        onViewReady(view)
        return view
    }

    func updateNSView(_ nsView: TrackpadSignatureCaptureView, context: Context) {
        if nsView.inputMode != state.inputMode {
            nsView.inputMode = state.inputMode
        }
    }
}

// MARK: - AppKit Direct Trackpad Indirect-Touch & Mouse Capture Surface

@MainActor
public final class TrackpadSignatureCaptureView: NSView {
    /// Typical 14"/16" MacBook Pro Force Touch trackpad physical dimensions in 72ppi points (~1.60:1).
    public nonisolated static let defaultTrackpadDeviceSize = CGSize(width: 453.0, height: 283.0)

    public var inputMode: SignatureInputMode = .trackpad {
        didSet {
            if inputMode == .mouse {
                stopTrackpadCapture()
            }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    /// `(isCapturingTrackpad, isHoverAiming, strokeCount, hasContent)`
    public var onStateChanged: ((Bool, Bool, Int, Bool) -> Void)?
    /// Fires whenever trackpad capture activates or deactivates so the panel controller can
    /// install/uninstall its local gesture & click-swallowing monitor.
    public var onCaptureActiveChanged: ((Bool) -> Void)?

    private var completedStrokes: [[RawSignatureSample]] = []
    private var activeStroke: [RawSignatureSample] = []
    private var activeTouchID: AnyHashable?
    private var ignoredTouchIDs: Set<AnyHashable> = []
    private var ignoreTouchesUntilFreshBegan = false
    private var suppressUntilAllLifted = false
    private var isMouseDrawing = false

    private var isCapturingTrackpad = false
    private var isShiftHeld = false
    private var isHoverAiming = false
    private var liveCursorPoint: CGPoint?
    private var lastLiftPoint: CGPoint?
    private var lastKnownDeviceSize: CGSize = defaultTrackpadDeviceSize

    private nonisolated(unsafe) var isCursorLocked = false

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    internal var isCapturingTrackpadForTesting: Bool { isCapturingTrackpad }
    internal var isHoverAimingForTesting: Bool { isHoverAiming }
    internal var liveCursorPointForTesting: CGPoint? { liveCursorPoint }
    internal var lastLiftPointForTesting: CGPoint? { lastLiftPoint }
    internal var completedStrokesForTesting: [[RawSignatureSample]] { completedStrokes }
    internal var activeStrokeForTesting: [RawSignatureSample] { activeStroke }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        allowedTouchTypes = [.indirect]
        // Opt in to resting touches so macOS `TrackpadHandResting=1` never suppresses single-finger
        // strokes that start near the left/right edges of the trackpad.
        wantsRestingTouches = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if isCursorLocked {
            isCursorLocked = false
            CGAssociateMouseAndMouseCursorPosition(1)
            Task { @MainActor in
                NSCursor.unhide()
            }
        }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            stopTrackpadCapture()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: inputMode == .mouse ? .crosshair : .pointingHand)
    }

    // MARK: - Trackpad Capture Lifecycle

    public func startTrackpadCapture(fromClick: Bool = false) {
        guard inputMode == .trackpad, !isCapturingTrackpad else { return }
        isCapturingTrackpad = true
        activeTouchID = nil
        activeStroke = []
        ignoredTouchIDs.removeAll()
        ignoreTouchesUntilFreshBegan = fromClick
        suppressUntilAllLifted = false
        isShiftHeld = NSEvent.modifierFlags.contains(.shift)
        isHoverAiming = false
        liveCursorPoint = nil
        window?.makeFirstResponder(self)
        setCursorLocked(true)
        notifyState()
        onCaptureActiveChanged?(true)
        needsDisplay = true
    }

    public func stopTrackpadCapture() {
        commitActiveStrokeIfNeeded()
        activeTouchID = nil
        ignoredTouchIDs.removeAll()
        ignoreTouchesUntilFreshBegan = false
        suppressUntilAllLifted = false
        isHoverAiming = false
        liveCursorPoint = nil
        let wasCapturing = isCapturingTrackpad
        let changed = isCapturingTrackpad || isCursorLocked
        isCapturingTrackpad = false
        setCursorLocked(false)
        if wasCapturing {
            onCaptureActiveChanged?(false)
        }
        if changed {
            notifyState()
            needsDisplay = true
        }
    }

    public func undoLastStroke() {
        if !activeStroke.isEmpty {
            activeStroke.removeAll()
        } else if !completedStrokes.isEmpty {
            completedStrokes.removeLast()
        }
        lastLiftPoint = completedStrokes.last?.last?.point
        notifyState()
        needsDisplay = true
    }

    public func clearAll() {
        completedStrokes.removeAll()
        activeStroke.removeAll()
        activeTouchID = nil
        liveCursorPoint = nil
        lastLiftPoint = nil
        isHoverAiming = false
        notifyState()
        needsDisplay = true
    }

    public func buildSavedSignature() -> SavedSignature? {
        var all = completedStrokes
        if !activeStroke.isEmpty {
            all.append(activeStroke)
        }
        let targetSize = (bounds.width > 10 && bounds.height > 10) ? bounds.size : CGSize(width: 448, height: 256)
        return SavedSignature.makeNormalized(from: all, canvasSize: targetSize)
    }

    /// Programmatic injection helper for deterministic unit tests verifying trackpad coordinate mapping.
    internal func appendNormalizedTrackpadStrokeForTesting(
        _ normalizedPoints: [CGPoint],
        deviceSize: CGSize = defaultTrackpadDeviceSize
    ) {
        let mapped = normalizedPoints.enumerated().map { idx, np in
            RawSignatureSample(
                point: Self.mapTrackpadNormalizedPoint(np, deviceSize: deviceSize, into: bounds),
                timestamp: Double(idx) * 0.012
            )
        }
        if !mapped.isEmpty {
            completedStrokes.append(mapped)
            lastLiftPoint = mapped.last?.point
            notifyState()
            needsDisplay = true
        }
    }

    /// Programmatic injection helper for deterministic unit tests of the touch state machine
    /// (lift-and-continue absolute coordinates, click-finger bleed guard, Shift hover-aim, palm rejection).
    internal func processTrackpadTouchesForTesting(
        _ touches: [TrackpadTouchSnapshot],
        timestamp: TimeInterval,
        shiftPressed: Bool = false
    ) {
        isShiftHeld = shiftPressed
        handleTrackpadTouches(touches, timestamp: timestamp, shiftPressed: shiftPressed)
    }

    private func setCursorLocked(_ locked: Bool) {
        guard isCursorLocked != locked else { return }
        isCursorLocked = locked
        if locked {
            CGAssociateMouseAndMouseCursorPosition(0)
            NSCursor.hide()
        } else {
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
        }
    }

    // MARK: - Indirect Trackpad Touch & Modifier Handling

    public func handleModifierFlagsChanged(_ flags: NSEvent.ModifierFlags, timestamp: TimeInterval) {
        let shiftPressed = flags.contains(.shift)
        guard shiftPressed != isShiftHeld else { return }
        isShiftHeld = shiftPressed

        guard isCapturingTrackpad, inputMode == .trackpad, activeTouchID != nil, let pt = liveCursorPoint else {
            return
        }

        if shiftPressed && !isHoverAiming {
            // Holding Shift mid-stroke lifts the pen cleanly into hover-aim mode at the current spot
            commitActiveStrokeIfNeeded()
            lastLiftPoint = pt
            isHoverAiming = true
            notifyState()
            needsDisplay = true
        } else if !shiftPressed && isHoverAiming {
            // Releasing Shift drops ink immediately at the exact aimed trackpad coordinate
            isHoverAiming = false
            activeStroke = [RawSignatureSample(point: pt, timestamp: timestamp)]
            notifyState()
            needsDisplay = true
        }
    }

    public func handleTrackpadGestureEvent(_ event: NSEvent) {
        guard isCapturingTrackpad, inputMode == .trackpad else { return }
        let rawTouches = event.touches(matching: .any, in: nil)
            .filter { $0.type == .indirect }
        let snapshots = rawTouches.map { touch in
            TrackpadTouchSnapshot(
                id: Self.hashableTouchID(for: touch),
                phase: touch.phase,
                normalizedPosition: touch.normalizedPosition,
                deviceSize: touch.deviceSize,
                isResting: touch.isResting
            )
        }
        let shiftPressed = event.modifierFlags.contains(.shift)
        isShiftHeld = shiftPressed
        handleTrackpadTouches(snapshots, timestamp: event.timestamp, shiftPressed: shiftPressed)
    }

    private static func hashableTouchID(for touch: NSTouch) -> AnyHashable {
        if let obj = touch.identity as? NSObject {
            return AnyHashable(obj)
        }
        return AnyHashable(String(describing: touch.identity))
    }

    internal func handleTrackpadTouches(
        _ allTouches: [TrackpadTouchSnapshot],
        timestamp: TimeInterval,
        shiftPressed: Bool
    ) {
        guard isCapturingTrackpad, inputMode == .trackpad else { return }

        // Keep projection frame aligned with the real physical trackpad hardware aspect ratio
        if let devTouch = allTouches.first(where: { $0.deviceSize.width > 10 && $0.deviceSize.height > 10 }) {
            let newDev = devTouch.deviceSize
            if abs(newDev.width - lastKnownDeviceSize.width) > 1.0 || abs(newDev.height - lastKnownDeviceSize.height) > 1.0 {
                lastKnownDeviceSize = newDev
            }
        }

        let touchingAll = allTouches.filter {
            $0.phase == .began || $0.phase == .moved || $0.phase == .stationary
        }
        let endedAll = allTouches.filter {
            $0.phase == .ended || $0.phase == .cancelled
        }

        // Clean up any ignored click-finger IDs once lifted
        for ended in endedAll {
            ignoredTouchIDs.remove(ended.id)
        }
        if touchingAll.isEmpty {
            ignoredTouchIDs.removeAll()
            ignoreTouchesUntilFreshBegan = false
        }

        // Guard against the initial click-to-start finger bleeding into stroke 1:
        // ignore any touch that was already down (`.moved`/`.stationary`) when capture began,
        // until a genuine `.began` touch arrives or all touches lift.
        if ignoreTouchesUntilFreshBegan {
            for t in touchingAll where t.phase != .began {
                ignoredTouchIDs.insert(t.id)
            }
            if touchingAll.contains(where: { $0.phase == .began && !ignoredTouchIDs.contains($0.id) }) {
                ignoreTouchesUntilFreshBegan = false
            }
        }

        let eligibleTouching = touchingAll.filter { !ignoredTouchIDs.contains($0.id) }

        // Smart palm rejection without suppressing single-finger edge strokes:
        // - If any non-resting touch exists alongside resting palm touches, isolate the non-resting touches.
        // - If ONLY 1 touch is on the pad and macOS marked it resting (common near edges when
        //   TrackpadHandResting=1), still honor it so the entire trackpad surface is usable edge-to-edge.
        let nonResting = eligibleTouching.filter { !$0.isResting }
        let effectiveTouching: [TrackpadTouchSnapshot]
        if !nonResting.isEmpty {
            effectiveTouching = nonResting
        } else if eligibleTouching.count == 1 {
            effectiveTouching = eligibleTouching
        } else {
            effectiveTouching = []
        }

        // Multi-finger guard: commit active stroke and wait for a clean lift before accepting next stroke
        if effectiveTouching.count > 1 {
            if let lastPt = activeStroke.last?.point ?? liveCursorPoint {
                lastLiftPoint = lastPt
            }
            commitActiveStrokeIfNeeded()
            activeTouchID = nil
            liveCursorPoint = nil
            isHoverAiming = false
            suppressUntilAllLifted = true
            notifyState()
            needsDisplay = true
            return
        }

        if suppressUntilAllLifted {
            if touchingAll.isEmpty {
                suppressUntilAllLifted = false
            } else {
                return
            }
        }

        // Continue or finish an already-tracked finger
        if let trackedID = activeTouchID {
            if let finished = endedAll.first(where: { $0.id == trackedID }) {
                let pt = Self.mapTrackpadNormalizedPoint(
                    finished.normalizedPosition,
                    deviceSize: finished.deviceSize,
                    into: bounds
                )
                if !isHoverAiming {
                    appendSampleIfMoved(point: pt, timestamp: timestamp, minDistance: 0.5)
                    commitActiveStrokeIfNeeded()
                }
                lastLiftPoint = pt
                activeTouchID = nil
                liveCursorPoint = nil
                isHoverAiming = false
                notifyState()
                needsDisplay = true
                return
            }

            if let active = effectiveTouching.first(where: { $0.id == trackedID }) {
                let pt = Self.mapTrackpadNormalizedPoint(
                    active.normalizedPosition,
                    deviceSize: active.deviceSize,
                    into: bounds
                )
                liveCursorPoint = pt
                if shiftPressed {
                    if !isHoverAiming {
                        commitActiveStrokeIfNeeded()
                        lastLiftPoint = pt
                        isHoverAiming = true
                    }
                    notifyState()
                    needsDisplay = true
                } else {
                    if isHoverAiming {
                        isHoverAiming = false
                        activeStroke = [RawSignatureSample(point: pt, timestamp: timestamp)]
                        notifyState()
                        needsDisplay = true
                    } else {
                        appendSampleIfMoved(point: pt, timestamp: timestamp)
                        needsDisplay = true
                    }
                }
                return
            }

            // Defensive cleanup if tracked touch vanished without an explicit `.ended` phase
            if let lastPt = activeStroke.last?.point ?? liveCursorPoint {
                lastLiftPoint = lastPt
            }
            commitActiveStrokeIfNeeded()
            activeTouchID = nil
            liveCursorPoint = nil
            isHoverAiming = false
            notifyState()
            needsDisplay = true
        }

        // Start tracking a fresh single finger at its exact absolute trackpad coordinate
        guard let candidate = effectiveTouching.first else { return }
        if ignoreTouchesUntilFreshBegan && candidate.phase != .began {
            return
        }

        let pt = Self.mapTrackpadNormalizedPoint(
            candidate.normalizedPosition,
            deviceSize: candidate.deviceSize,
            into: bounds
        )
        activeTouchID = candidate.id
        liveCursorPoint = pt
        if shiftPressed {
            isHoverAiming = true
        } else {
            isHoverAiming = false
            commitActiveStrokeIfNeeded()
            activeStroke = [RawSignatureSample(point: pt, timestamp: timestamp)]
        }
        notifyState()
        needsDisplay = true
    }

    public override func touchesBegan(with event: NSEvent) {
        guard isCapturingTrackpad, inputMode == .trackpad else {
            super.touchesBegan(with: event)
            return
        }
        handleTrackpadGestureEvent(event)
    }

    public override func touchesMoved(with event: NSEvent) {
        guard isCapturingTrackpad, inputMode == .trackpad else {
            super.touchesMoved(with: event)
            return
        }
        handleTrackpadGestureEvent(event)
    }

    public override func touchesEnded(with event: NSEvent) {
        guard isCapturingTrackpad, inputMode == .trackpad else {
            super.touchesEnded(with: event)
            return
        }
        handleTrackpadGestureEvent(event)
    }

    public override func touchesCancelled(with event: NSEvent) {
        guard isCapturingTrackpad, inputMode == .trackpad else {
            super.touchesCancelled(with: event)
            return
        }
        handleTrackpadGestureEvent(event)
    }

    // MARK: - Mouse Input (Trackpad Click-to-Start & Mouse-Draw Fallback)

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if inputMode == .trackpad {
            if isCapturingTrackpad {
                // Never abort trackpad capture on mouseDown: macOS Tap-to-Click (Clicking=1)
                // and Force Touch presses during short strokes synthesize leftMouseDown.
                // Exit capture exclusively via keyboard (Enter/Esc saves, Space pauses, Cmd+W cancels).
                return
            }
            startTrackpadCapture(fromClick: true)
            return
        }

        isMouseDrawing = true
        let pt = clampedPadPoint(convert(event.locationInWindow, from: nil))
        activeStroke = [RawSignatureSample(point: pt, timestamp: event.timestamp)]
        notifyState()
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        guard inputMode == .mouse, isMouseDrawing else { return }
        let pt = clampedPadPoint(convert(event.locationInWindow, from: nil))
        appendSampleIfMoved(point: pt, timestamp: event.timestamp)
    }

    public override func mouseUp(with event: NSEvent) {
        guard inputMode == .mouse, isMouseDrawing else { return }
        let pt = clampedPadPoint(convert(event.locationInWindow, from: nil))
        appendSampleIfMoved(point: pt, timestamp: event.timestamp, minDistance: 0.5)
        isMouseDrawing = false
        commitActiveStrokeIfNeeded()
        notifyState()
        needsDisplay = true
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        if inputMode == .trackpad {
            // Outer warm archival mat distinguishing the exact 1:1 trackpad surface inside
            ctx.setFillColor(NSColor(hex: 0xF1EEE8).cgColor)
            ctx.fill(bounds)

            let projRect = Self.trackpadProjectionRect(for: bounds, deviceSize: lastKnownDeviceSize)
            drawTrackpadSurfaceFrame(projRect, in: ctx)
            drawSignatureBaseline(in: projRect, horizontalInset: 16, in: ctx)
        } else {
            ctx.setFillColor(NSColor(hex: 0xFAF9F6).cgColor)
            ctx.fill(bounds)
            drawSignatureBaseline(in: bounds, horizontalInset: 24, in: ctx)
        }

        // Draw live calligraphic ink strokes
        let inkColor = NSColor(hex: 0x141312).cgColor
        for stroke in completedStrokes {
            drawLiveStroke(stroke, color: inkColor, in: ctx)
        }
        if !activeStroke.isEmpty {
            drawLiveStroke(activeStroke, color: inkColor, in: ctx)
        }

        // Draw UI-only spatial continuation guides in Trackpad mode (never exported to SavedSignature)
        if inputMode == .trackpad && isCapturingTrackpad {
            drawTrackpadCursorFeedback(in: ctx)
        }
    }

    private func drawTrackpadSurfaceFrame(_ rect: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        let cornerRadius: CGFloat = 8.0
        let framePath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        // Bright archival signing surface representing the exact physical glass trackpad 1:1
        ctx.setFillColor(NSColor(hex: 0xFCFBF8).cgColor)
        ctx.addPath(framePath)
        ctx.fillPath()

        // Delicate 4x2 proportion hairlines for multi-character Chinese writing alignment
        ctx.saveGState()
        ctx.addPath(framePath)
        ctx.clip()
        ctx.setStrokeColor(NSColor(hex: 0xB8B1A6).withAlphaComponent(0.24).cgColor)
        ctx.setLineWidth(0.75)
        ctx.setLineDash(phase: 0, lengths: [2.5, 4.0])

        let midY = rect.midY.rounded() + 0.5
        ctx.move(to: CGPoint(x: rect.minX, y: midY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: midY))

        for fraction in [0.25, 0.50, 0.75] as [CGFloat] {
            let x = (rect.minX + rect.width * fraction).rounded() + 0.5
            ctx.move(to: CGPoint(x: x, y: rect.minY))
            ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        ctx.strokePath()
        ctx.restoreGState()

        // Dashed 1:1 physical trackpad perimeter
        let borderColor = isCapturingTrackpad
            ? DarkroomTheme.nsAccentAmber.withAlphaComponent(0.55)
            : NSColor(hex: 0xC9C2B6)
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(isCapturingTrackpad ? 1.25 : 1.0)
        ctx.setLineDash(phase: 0, lengths: [5.0, 4.0])
        ctx.addPath(framePath)
        ctx.strokePath()

        // Crisp L-shaped registration corners matching Darkroom viewfinder language
        ctx.setLineDash(phase: 0, lengths: [])
        let tickColor = isCapturingTrackpad
            ? DarkroomTheme.nsAccentAmber
            : NSColor(hex: 0xA8A196)
        ctx.setStrokeColor(tickColor.cgColor)
        ctx.setLineWidth(1.75)
        ctx.setLineCap(.round)
        let tick: CGFloat = 9.0
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX + 1, y: rect.minY + 1), 1, 1),
            (CGPoint(x: rect.maxX - 1, y: rect.minY + 1), -1, 1),
            (CGPoint(x: rect.minX + 1, y: rect.maxY - 1), 1, -1),
            (CGPoint(x: rect.maxX - 1, y: rect.maxY - 1), -1, -1),
        ]
        for (c, dx, dy) in corners {
            ctx.move(to: CGPoint(x: c.x + dx * tick, y: c.y))
            ctx.addLine(to: c)
            ctx.addLine(to: CGPoint(x: c.x, y: c.y + dy * tick))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawSignatureBaseline(in area: CGRect, horizontalInset: CGFloat, in ctx: CGContext) {
        let baselineY = (area.minY + area.height * 0.78).rounded() + 0.5
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(hex: 0xD8D3CA).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: area.minX + horizontalInset, y: baselineY))
        ctx.addLine(to: CGPoint(x: area.maxX - horizontalInset, y: baselineY))
        ctx.strokePath()

        let xSize: CGFloat = 7.0
        let xCenter = CGPoint(x: area.minX + horizontalInset + 6, y: baselineY - 10)
        ctx.setStrokeColor(NSColor(hex: 0xB8B1A6).cgColor)
        ctx.setLineWidth(1.25)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: xCenter.x - xSize / 2, y: xCenter.y - xSize / 2))
        ctx.addLine(to: CGPoint(x: xCenter.x + xSize / 2, y: xCenter.y + xSize / 2))
        ctx.move(to: CGPoint(x: xCenter.x + xSize / 2, y: xCenter.y - xSize / 2))
        ctx.addLine(to: CGPoint(x: xCenter.x - xSize / 2, y: xCenter.y + xSize / 2))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawTrackpadCursorFeedback(in ctx: CGContext) {
        ctx.saveGState()
        if let pt = liveCursorPoint {
            if isHoverAiming {
                // High-clarity amber aiming crosshair while Shift is held (no ink drawn)
                let arm: CGFloat = 10.0
                ctx.setStrokeColor(DarkroomTheme.nsAccentAmber.cgColor)
                ctx.setLineWidth(1.4)
                ctx.move(to: CGPoint(x: pt.x - arm, y: pt.y))
                ctx.addLine(to: CGPoint(x: pt.x + arm, y: pt.y))
                ctx.move(to: CGPoint(x: pt.x, y: pt.y - arm))
                ctx.addLine(to: CGPoint(x: pt.x, y: pt.y + arm))
                ctx.strokePath()

                let ringR: CGFloat = 5.5
                let ringRect = CGRect(x: pt.x - ringR, y: pt.y - ringR, width: ringR * 2, height: ringR * 2)
                ctx.setFillColor(DarkroomTheme.nsAccentAmber.withAlphaComponent(0.18).cgColor)
                ctx.fillEllipse(in: ringRect)
                ctx.setStrokeColor(DarkroomTheme.nsAccentAmber.cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: ringRect)
            } else {
                // Subtle live pen-nib halo tracking active finger position
                let haloR: CGFloat = 4.5
                let haloRect = CGRect(x: pt.x - haloR, y: pt.y - haloR, width: haloR * 2, height: haloR * 2)
                ctx.setStrokeColor(DarkroomTheme.nsAccentAmber.withAlphaComponent(0.85).cgColor)
                ctx.setLineWidth(1.3)
                ctx.strokeEllipse(in: haloRect)
            }
        } else if let liftPt = lastLiftPoint {
            // Soft reference anchor where the previous stroke ended, aiding finger continuation
            let arm: CGFloat = 6.0
            ctx.setStrokeColor(DarkroomTheme.nsAccentAmber.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(1.1)
            ctx.move(to: CGPoint(x: liftPt.x - arm, y: liftPt.y))
            ctx.addLine(to: CGPoint(x: liftPt.x + arm, y: liftPt.y))
            ctx.move(to: CGPoint(x: liftPt.x, y: liftPt.y - arm))
            ctx.addLine(to: CGPoint(x: liftPt.x, y: liftPt.y + arm))
            ctx.strokePath()

            let dotR: CGFloat = 2.2
            ctx.setFillColor(DarkroomTheme.nsAccentAmber.withAlphaComponent(0.75).cgColor)
            ctx.fillEllipse(in: CGRect(x: liftPt.x - dotR, y: liftPt.y - dotR, width: dotR * 2, height: dotR * 2))
        }
        ctx.restoreGState()
    }

    private func drawLiveStroke(_ samples: [RawSignatureSample], color: CGColor, in ctx: CGContext) {
        guard !samples.isEmpty else { return }
        let baseWidth: CGFloat = 3.0
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if samples.count == 1 {
            let p = samples[0].point
            let r = baseWidth * 0.55
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            ctx.restoreGState()
            return
        }

        var prevMid = samples[0].point
        for i in 1..<samples.count {
            let prev = samples[i - 1]
            let curr = samples[i]
            let nextMid = (i == samples.count - 1)
                ? curr.point
                : CGPoint(x: (prev.point.x + curr.point.x) * 0.5, y: (prev.point.y + curr.point.y) * 0.5)
            let dt = max(0.004, curr.timestamp - prev.timestamp)
            let speed = hypot(curr.point.x - prev.point.x, curr.point.y - prev.point.y) / CGFloat(dt)
            let t = min(max(speed / 720.0, 0.0), 1.0)
            let width = baseWidth * (1.22 - t * 0.56)
            ctx.setLineWidth(max(1.2, width))
            ctx.beginPath()
            ctx.move(to: prevMid)
            ctx.addQuadCurve(to: nextMid, control: prev.point)
            ctx.strokePath()
            prevMid = nextMid
        }
        ctx.restoreGState()
    }

    // MARK: - Helpers

    /// Returns the exact flipped-coordinate rectangle inside `bounds` corresponding 1:1 to the physical
    /// trackpad glass surface `[0, 1] × [0, 1]`, preserving the hardware aspect ratio (`deviceSize`).
    public nonisolated static func trackpadProjectionRect(
        for bounds: CGRect,
        deviceSize: CGSize = defaultTrackpadDeviceSize
    ) -> CGRect {
        let insetX: CGFloat = 12
        let insetY: CGFloat = 12
        let availW = max(1, bounds.width - insetX * 2)
        let availH = max(1, bounds.height - insetY * 2)

        let devW = deviceSize.width > 10 ? deviceSize.width : defaultTrackpadDeviceSize.width
        let devH = deviceSize.height > 10 ? deviceSize.height : defaultTrackpadDeviceSize.height
        let devAspect = devW / devH
        let padAspect = availW / availH

        let projW: CGFloat
        let projH: CGFloat
        if devAspect > padAspect {
            projW = availW
            projH = availW / devAspect
        } else {
            projH = availH
            projW = availH * devAspect
        }

        let originX = insetX + (availW - projW) * 0.5
        let originY = insetY + (availH - projH) * 0.5
        return CGRect(x: originX, y: originY, width: projW, height: projH)
    }

    /// Maps physical trackpad normalized coordinates (`[0, 1] × [0, 1]`, bottom-left origin) into flipped pad coordinates
    /// while preserving the trackpad's true physical aspect ratio (`deviceSize`) so signatures never stretch.
    public nonisolated static func mapTrackpadNormalizedPoint(
        _ normalized: CGPoint,
        deviceSize: CGSize,
        into bounds: CGRect
    ) -> CGPoint {
        let rect = trackpadProjectionRect(for: bounds, deviceSize: deviceSize)
        let nx = min(max(normalized.x, 0.0), 1.0)
        let ny = min(max(normalized.y, 0.0), 1.0)
        return CGPoint(
            x: rect.minX + nx * rect.width,
            y: rect.minY + (1.0 - ny) * rect.height
        )
    }

    private func clampedPadPoint(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(6, pt.x), max(6, bounds.width - 6)),
            y: min(max(6, pt.y), max(6, bounds.height - 6))
        )
    }

    private func appendSampleIfMoved(point: CGPoint, timestamp: TimeInterval, minDistance: CGFloat = 1.2) {
        if let last = activeStroke.last {
            guard hypot(point.x - last.point.x, point.y - last.point.y) >= minDistance else { return }
        }
        activeStroke.append(RawSignatureSample(point: point, timestamp: timestamp))
        notifyState()
        needsDisplay = true
    }

    private func commitActiveStrokeIfNeeded() {
        guard !activeStroke.isEmpty else { return }
        completedStrokes.append(activeStroke)
        activeStroke.removeAll()
    }

    private func notifyState() {
        let count = completedStrokes.count + (activeStroke.isEmpty ? 0 : 1)
        onStateChanged?(isCapturingTrackpad, isHoverAiming, count, count > 0)
    }
}
