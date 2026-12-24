import AppKit
import SwiftUI

@MainActor
public final class ToastHUDController {
    public enum Tone {
        case success
        case warning
        case error
    }

    private var panel: NonActivatingHUDPanel?
    private var dismissTask: Task<Void, Never>?

    internal var panelForTesting: NonActivatingHUDPanel? { panel }

    public init() {}

    public func show(
        title: String,
        subtitle: String? = nil,
        tone: Tone = .success,
        actionTitle: String? = nil,
        duration: TimeInterval = 2.6,
        level: NSWindow.Level = .floating,
        onAction: (() -> Void)? = nil
    ) {
        dismissTask?.cancel()
        panel?.orderOut(nil)
        panel?.close()

        let contentView = ToastPillView(
            title: title,
            subtitle: subtitle,
            tone: tone,
            actionTitle: actionTitle,
            onAction: { [weak self] in
                onAction?()
                self?.dismiss()
            },
            onClose: { [weak self] in
                self?.dismiss()
            }
        )

        let (host, fit) = HostedPanelContent.measure(contentView)
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }) ?? NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)

        let frame = NSRect(
            x: vis.maxX - fit.width - 20,
            y: vis.minY + 20,
            width: fit.width,
            height: fit.height
        )

        let hud = NonActivatingHUDPanel(contentRect: frame, level: level, ignoresMouseEvents: false)
        HostedPanelContent.attach(host, size: fit, to: hud)
        hud.alphaValue = 0
        hud.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            hud.animator().alphaValue = 1.0
        }

        panel = hud

        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    public func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        guard let current = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            current.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                current.orderOut(nil)
                current.close()
            }
        })
    }
}

private struct ToastPillView: View {
    let title: String
    let subtitle: String?
    let tone: ToastHUDController.Tone
    let actionTitle: String?
    let onAction: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(iconColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.textPrimary)
                    .fixedSize(horizontal: true, vertical: false)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(DarkroomTheme.monoFont(size: 11, weight: .regular))
                        .foregroundStyle(DarkroomTheme.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            if let actionTitle {
                Button(action: onAction) {
                    Text(actionTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DarkroomTheme.accentAmber)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(DarkroomTheme.accentAmberSoft)
                        )
                }
                .buttonStyle(.plain)
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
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

    private var iconName: String {
        switch tone {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var iconColor: Color {
        switch tone {
        case .success: return DarkroomTheme.semanticConfirm
        case .warning: return DarkroomTheme.accentAmber
        case .error: return DarkroomTheme.semanticDanger
        }
    }
}
