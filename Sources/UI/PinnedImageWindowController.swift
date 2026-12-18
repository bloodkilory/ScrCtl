import AppKit
import CoreGraphics
import SwiftUI

@MainActor
public final class PinnedImageWindowController {
    private var panels: [ObjectIdentifier: PinPanelEntry] = [:]

    private final class PinPanelEntry {
        let panel: NSPanel
        let image: CGImage
        let logicalSize: CGSize
        var scale: CGFloat = 1.0

        init(panel: NSPanel, image: CGImage, logicalSize: CGSize) {
            self.panel = panel
            self.image = image
            self.logicalSize = logicalSize
        }
    }

    public init() {}

    public func pin(
        image: CGImage,
        atAppKitRect rect: CGRect,
        onEdit: @escaping (CGImage) -> Void,
        onSave: @escaping (CGImage) -> Void,
        onCopy: @escaping (CGImage) -> Void
    ) {
        let panel = PinnedFloatingPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false

        let entry = PinPanelEntry(panel: panel, image: image, logicalSize: rect.size)
        let key = ObjectIdentifier(panel)

        let view = PinnedImageRootView(
            image: image,
            onCopy: { [weak self] in
                onCopy(image)
                self?.close(key: key)
            },
            onEdit: { [weak self] in
                self?.close(key: key)
                onEdit(image)
            },
            onSave: {
                onSave(image)
            },
            onClose: { [weak self] in
                self?.close(key: key)
            },
            onZoom: { [weak self] delta in
                self?.scale(key: key, delta: delta)
            }
        )

        HostedPanelContent.install(view, in: panel, fixedSize: rect.size)
        panel.onDoubleClick = {
            onCopy(image)
        }
        panel.onEscape = { [weak self] in
            self?.close(key: key)
        }
        panel.orderFrontRegardless()
        panels[key] = entry
    }

    private func scale(key: ObjectIdentifier, delta: CGFloat) {
        guard let entry = panels[key] else { return }
        let factor: CGFloat = delta > 0 ? 1.08 : 0.92
        let newScale = min(max(0.25, entry.scale * factor), 3.0)
        entry.scale = newScale
        let oldFrame = entry.panel.frame
        let newSize = CGSize(
            width: max(60, entry.logicalSize.width * newScale),
            height: max(60, entry.logicalSize.height * newScale)
        )
        let newOrigin = CGPoint(
            x: oldFrame.midX - newSize.width / 2,
            y: oldFrame.midY - newSize.height / 2
        )
        entry.panel.setFrame(CGRect(origin: newOrigin, size: newSize), display: true)
    }

    private func close(key: ObjectIdentifier) {
        guard let entry = panels.removeValue(forKey: key) else { return }
        entry.panel.orderOut(nil)
        entry.panel.close()
    }
}

private final class PinnedFloatingPanel: NSPanel {
    var onDoubleClick: (() -> Void)?
    var onEscape: (() -> Void)?

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

private struct PinnedImageRootView: View {
    let image: CGImage
    let onCopy: () -> Void
    let onEdit: () -> Void
    let onSave: () -> Void
    let onClose: () -> Void
    let onZoom: (CGFloat) -> Void

    @State private var isHovered = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(decorative: image, scale: 1.0)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(isHovered ? DarkroomTheme.accentAmber : DarkroomTheme.borderHairline, lineWidth: isHovered ? 1.5 : 1)
                )

            if isHovered {
                HStack(spacing: 4) {
                    DarkroomToolbarIconButton(systemName: "pencil", tooltip: "进入编辑", size: 24, action: onEdit)
                    DarkroomToolbarIconButton(systemName: "square.and.arrow.down", tooltip: "保存", size: 24, action: onSave)
                    DarkroomToolbarIconButton(systemName: "checkmark", tooltip: "复制并关闭", tint: DarkroomTheme.semanticConfirm, size: 24, action: onCopy)
                    DarkroomToolbarIconButton(systemName: "xmark", tooltip: "关闭贴图", tint: DarkroomTheme.semanticDanger, size: 24, action: onClose)
                }
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                        .fill(DarkroomTheme.surfacePanel.opacity(0.95))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                        .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
                )
                .padding(6)
                .transition(.opacity)
            }
        }
        .onHover { hovered in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovered
            }
        }
        .background(ScrollWheelCatcher(onScroll: onZoom))
    }
}

private struct ScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> WheelView {
        let view = WheelView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: WheelView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class WheelView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        override func scrollWheel(with event: NSEvent) {
            if abs(event.scrollingDeltaY) > 0.2 {
                onScroll?(event.scrollingDeltaY)
            }
        }
    }
}
