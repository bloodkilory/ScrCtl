import AppKit
import SwiftUI

/// Preferred placement side relative to the hovered toolbar control.
public enum DarkroomTooltipEdge: Equatable, Sendable {
    case top
    case bottom
}

/// Parsed tooltip content separating concise label text from an optional trailing shortcut keycap.
public struct DarkroomTooltipSpec: Equatable, Sendable {
    public let title: String
    public let shortcut: String?

    public init(title: String, shortcut: String? = nil) {
        self.title = title
        self.shortcut = shortcut
    }

    /// Parses `"保存原图 (⌘S)"` -> `(title: "保存原图", shortcut: "⌘S")`,
    /// while leaving plain labels like `"矩形"` or Chinese parentheticals untouched.
    public static func parse(_ raw: String) -> DarkroomTooltipSpec {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(")"),
              let openIdx = trimmed.lastIndex(of: "(") else {
            return DarkroomTooltipSpec(title: trimmed, shortcut: nil)
        }
        let closeIdx = trimmed.index(before: trimmed.endIndex)
        guard openIdx < closeIdx else {
            return DarkroomTooltipSpec(title: trimmed, shortcut: nil)
        }
        let candidate = String(trimmed[trimmed.index(after: openIdx)..<closeIdx])
            .trimmingCharacters(in: .whitespaces)
        let prefix = String(trimmed[..<openIdx])
            .trimmingCharacters(in: .whitespaces)

        guard !prefix.isEmpty, isShortcutToken(candidate) else {
            return DarkroomTooltipSpec(title: trimmed, shortcut: nil)
        }
        return DarkroomTooltipSpec(title: prefix, shortcut: candidate)
    }

    private static func isShortcutToken(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 10 else { return false }
        let knownKeys: Set<String> = ["Esc", "Enter", "Return", "Space", "Tab"]
        if knownKeys.contains(value) {
            return true
        }
        let shortcutSymbols: Set<Character> = ["⌘", "⇧", "⌥", "⌃", "[", "]"]
        if value.contains(where: { shortcutSymbols.contains($0) }) {
            return true
        }
        return false
    }
}

/// Pure screen-space placement helper ensuring tooltips stay crisp, aligned, and never clip off-screen.
public enum DarkroomTooltipPlacement {
    public static func frame(
        for tipSize: CGSize,
        anchorScreenRect: CGRect,
        screenFrame: CGRect,
        preferredEdge: DarkroomTooltipEdge = .top,
        gap: CGFloat = 7.0,
        edgeInset: CGFloat = 8.0
    ) -> CGRect {
        let width = max(1, ceil(tipSize.width))
        let height = max(1, ceil(tipSize.height))

        let minX = screenFrame.minX + edgeInset
        let maxX = max(minX, screenFrame.maxX - edgeInset - width)
        let centeredX = anchorScreenRect.midX - width / 2.0
        let x = min(max(minX, centeredX), maxX).rounded()

        let aboveY = anchorScreenRect.maxY + gap
        let belowY = anchorScreenRect.minY - gap - height
        let fitsAbove = (aboveY + height) <= (screenFrame.maxY - edgeInset)
        let fitsBelow = belowY >= (screenFrame.minY + edgeInset)

        let rawY: CGFloat
        switch preferredEdge {
        case .top:
            rawY = fitsAbove ? aboveY : (fitsBelow ? belowY : aboveY)
        case .bottom:
            rawY = fitsBelow ? belowY : (fitsAbove ? aboveY : belowY)
        }
        let minY = screenFrame.minY + edgeInset
        let maxY = max(minY, screenFrame.maxY - edgeInset - height)
        let y = min(max(minY, rawY), maxY).rounded()

        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Shared non-activating, click-through floating tooltip controller for all Darkroom toolbars.
/// Supports restrained cold-hover delay (260ms) with instant warm-handoff across adjacent icons.
@MainActor
public final class DarkroomTooltipController {
    public static let shared = DarkroomTooltipController()

    private static let coldHoverDelay: Duration = .milliseconds(260)
    private static let warmHandoffWindow: TimeInterval = 0.24

    private var panel: NonActivatingHUDPanel?
    private var showTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var activeToken: UUID?
    private var activeSpec: DarkroomTooltipSpec?
    private var lastVisibleTimestamp: Date = .distantPast

    internal var panelForTesting: NonActivatingHUDPanel? { panel }
    internal var activeSpecForTesting: DarkroomTooltipSpec? { activeSpec }

    public init() {}

    public func requestShow(
        token: UUID,
        text: String,
        anchorScreenRect: CGRect,
        anchorWindow: NSWindow,
        preferredEdge: DarkroomTooltipEdge = .top,
        verifyPointerInAnchor: Bool = true
    ) {
        let spec = DarkroomTooltipSpec.parse(text)
        guard !spec.title.isEmpty else {
            hideImmediately()
            return
        }

        hideTask?.cancel()
        hideTask = nil
        showTask?.cancel()
        showTask = nil

        let isWarm = (panel?.isVisible == true)
            || (Date().timeIntervalSince(lastVisibleTimestamp) <= Self.warmHandoffWindow)

        activeToken = token

        if isWarm {
            present(
                spec: spec,
                anchorScreenRect: anchorScreenRect,
                anchorWindow: anchorWindow,
                preferredEdge: preferredEdge,
                animatedMove: panel?.isVisible == true
            )
            return
        }

        showTask = Task { @MainActor [weak self, weak anchorWindow] in
            try? await Task.sleep(for: Self.coldHoverDelay)
            guard !Task.isCancelled,
                  let self,
                  self.activeToken == token,
                  let anchorWindow,
                  anchorWindow.isVisible,
                  anchorWindow.alphaValue > 0.05 else {
                return
            }
            if verifyPointerInAnchor {
                let pointer = NSEvent.mouseLocation
                guard anchorScreenRect.insetBy(dx: -6, dy: -6).contains(pointer) else {
                    return
                }
            }
            self.present(
                spec: spec,
                anchorScreenRect: anchorScreenRect,
                anchorWindow: anchorWindow,
                preferredEdge: preferredEdge,
                animatedMove: false
            )
        }
    }

    public func requestHide(token: UUID) {
        guard activeToken == token else { return }
        showTask?.cancel()
        showTask = nil
        activeToken = nil

        guard let currentPanel = panel, currentPanel.isVisible else { return }
        lastVisibleTimestamp = Date()

        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled, let self, self.activeToken == nil else { return }
            self.fadeOutAndClose()
        }
    }

    public func hideImmediately() {
        showTask?.cancel()
        showTask = nil
        hideTask?.cancel()
        hideTask = nil
        activeToken = nil
        activeSpec = nil
        guard let current = panel else { return }
        panel = nil
        current.orderOut(nil)
        current.close()
    }

    internal func showImmediatelyForTesting(
        token: UUID,
        text: String,
        anchorScreenRect: CGRect,
        anchorWindow: NSWindow,
        preferredEdge: DarkroomTooltipEdge = .top
    ) {
        let spec = DarkroomTooltipSpec.parse(text)
        activeToken = token
        present(
            spec: spec,
            anchorScreenRect: anchorScreenRect,
            anchorWindow: anchorWindow,
            preferredEdge: preferredEdge,
            animatedMove: false
        )
    }

    private func present(
        spec: DarkroomTooltipSpec,
        anchorScreenRect: CGRect,
        anchorWindow: NSWindow,
        preferredEdge: DarkroomTooltipEdge,
        animatedMove: Bool
    ) {
        activeSpec = spec
        let view = DarkroomTooltipPillView(spec: spec)
        let (host, fit) = HostedPanelContent.measure(view)

        let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: anchorScreenRect.midX, y: anchorScreenRect.midY)) })
            ?? anchorWindow.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let targetFrame = DarkroomTooltipPlacement.frame(
            for: fit,
            anchorScreenRect: anchorScreenRect,
            screenFrame: screenFrame,
            preferredEdge: preferredEdge
        )

        let targetLevel = NSWindow.Level(
            rawValue: max(anchorWindow.level.rawValue + 2, NSWindow.Level.screenSaver.rawValue + 2)
        )

        if let existing = panel {
            existing.level = targetLevel
            HostedPanelContent.attach(host, size: fit, to: existing)
            if animatedMove && existing.isVisible {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.09
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    existing.animator().setFrame(targetFrame, display: true)
                    existing.animator().alphaValue = 1.0
                }
            } else {
                existing.setFrame(targetFrame, display: true)
                existing.alphaValue = 0.0
                existing.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.11
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    existing.animator().alphaValue = 1.0
                }
            }
            existing.invalidateShadow()
        } else {
            let hud = NonActivatingHUDPanel(contentRect: targetFrame, level: targetLevel, ignoresMouseEvents: true)
            hud.hasShadow = true
            HostedPanelContent.attach(host, size: fit, to: hud)
            hud.alphaValue = 0.0
            hud.orderFrontRegardless()
            hud.invalidateShadow()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.11
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                hud.animator().alphaValue = 1.0
            }
            panel = hud
        }

        lastVisibleTimestamp = Date()
    }

    private func fadeOutAndClose() {
        guard let current = panel else { return }
        activeSpec = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.09
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            current.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.activeToken == nil, self.panel === current else { return }
                self.panel = nil
                current.orderOut(nil)
                current.close()
            }
        })
    }
}

// MARK: - Compact Darkroom Tooltip Pill

private struct DarkroomTooltipPillView: View {
    let spec: DarkroomTooltipSpec

    var body: some View {
        HStack(spacing: 6) {
            Text(spec.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DarkroomTheme.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if let shortcut = spec.shortcut, !shortcut.isEmpty {
                Text(shortcut)
                    .font(DarkroomTheme.monoFont(size: 9.5, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.textSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(DarkroomTheme.surfaceRaised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                    )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.white.opacity(0.05), lineWidth: 0.5)
                .padding(0.5)
        )
        .fixedSize()
    }
}

// MARK: - Environment & SwiftUI Modifier (Click-Through Active-Always Hover Anchor)

private struct DarkroomTooltipEdgeKey: EnvironmentKey {
    static let defaultValue: DarkroomTooltipEdge = .top
}

public extension EnvironmentValues {
    var darkroomTooltipPreferredEdge: DarkroomTooltipEdge {
        get { self[DarkroomTooltipEdgeKey.self] }
        set { self[DarkroomTooltipEdgeKey.self] = newValue }
    }
}

public extension View {
    /// Attaches a compact, restrained Darkroom floating hover tooltip without altering layout,
    /// clipping inside tight windows, or intercepting pointer clicks.
    func darkroomTooltip(_ text: String, preferredEdge: DarkroomTooltipEdge? = nil) -> some View {
        modifier(DarkroomTooltipModifier(text: text, explicitEdge: preferredEdge))
    }
}

private struct DarkroomTooltipModifier: ViewModifier {
    let text: String
    let explicitEdge: DarkroomTooltipEdge?
    @Environment(\.darkroomTooltipPreferredEdge) private var environmentEdge

    func body(content: Content) -> some View {
        content
            .background(
                DarkroomTooltipAnchorRepresentable(
                    text: text,
                    preferredEdge: explicitEdge ?? environmentEdge
                )
            )
            .accessibilityHint(text)
    }
}

private struct DarkroomTooltipAnchorRepresentable: NSViewRepresentable {
    let text: String
    let preferredEdge: DarkroomTooltipEdge

    func makeNSView(context: Context) -> DarkroomTooltipAnchorNSView {
        let view = DarkroomTooltipAnchorNSView()
        view.tooltipText = text
        view.preferredEdge = preferredEdge
        return view
    }

    func updateNSView(_ nsView: DarkroomTooltipAnchorNSView, context: Context) {
        let changed = (nsView.tooltipText != text) || (nsView.preferredEdge != preferredEdge)
        nsView.tooltipText = text
        nsView.preferredEdge = preferredEdge
        if changed {
            nsView.refreshIfHovered()
        }
    }

    static func dismantleNSView(_ nsView: DarkroomTooltipAnchorNSView, coordinator: ()) {
        nsView.hideIfNeeded()
    }
}

@MainActor
private final class DarkroomTooltipAnchorNSView: NSView {
    private let token = UUID()
    private var trackingArea: NSTrackingArea?
    private var isPointerInside = false

    var tooltipText: String = ""
    var preferredEdge: DarkroomTooltipEdge = .top

    /// Completely transparent to hit-testing so parent buttons/handles handle clicks & drags untouched.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        showTooltipIfVisible()
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        DarkroomTooltipController.shared.requestHide(token: token)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            hideIfNeeded()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidHide() {
        super.viewDidHide()
        hideIfNeeded()
    }

    func refreshIfHovered() {
        guard isPointerInside else { return }
        showTooltipIfVisible()
    }

    func hideIfNeeded() {
        isPointerInside = false
        DarkroomTooltipController.shared.requestHide(token: token)
    }

    private var isEffectivelyVisible: Bool {
        guard !isHiddenOrHasHiddenAncestor else { return false }
        var cursor: NSView? = self
        while let view = cursor {
            if view.alphaValue <= 0.05 { return false }
            cursor = view.superview
        }
        return true
    }

    private func showTooltipIfVisible() {
        guard !tooltipText.isEmpty,
              isEffectivelyVisible,
              let window,
              window.isVisible,
              window.alphaValue > 0.05,
              bounds.width > 0,
              bounds.height > 0 else {
            return
        }
        let rectInWindow = convert(bounds, to: nil)
        let screenRect = window.convertToScreen(rectInWindow)
        DarkroomTooltipController.shared.requestShow(
            token: token,
            text: tooltipText,
            anchorScreenRect: screenRect,
            anchorWindow: window,
            preferredEdge: preferredEdge
        )
    }
}
