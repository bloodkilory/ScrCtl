import AppKit
import CoreGraphics
import Observation
import SwiftUI

@MainActor
@Observable
public final class ScrollPreviewState {
    public var previewImage: CGImage?
    public var stitchedHeightPx: Int = 0
    public var stitchedWidthPx: Int = 0
    public var frameCount: Int = 1
    public var statusText: String = L10n.tr("scroll.preview.connecting")
}

@MainActor
public final class ScrollPreviewPanelController {
    private var borderPanel: NonActivatingHUDPanel?
    private var sidebarPanel: NonActivatingHUDPanel?
    private let state = ScrollPreviewState()

    internal var sidebarPanelForTesting: NonActivatingHUDPanel? { sidebarPanel }

    public init() {}

    public func present(
        aroundAppKitRect rect: CGRect,
        onScreen screen: NSScreen,
        initialImage: CGImage,
        onFinish: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        dismiss()

        state.previewImage = initialImage
        state.stitchedWidthPx = initialImage.width
        state.stitchedHeightPx = initialImage.height
        state.frameCount = 1
        state.statusText = L10n.tr("scroll.preview.connecting")

        // 1. Hollow border panel expanded slightly outward so it frames the region cleanly
        let borderFrame = rect.insetBy(dx: -3, dy: -3)
        let borderWin = NonActivatingHUDPanel(contentRect: borderFrame, level: .screenSaver, ignoresMouseEvents: true)
        let borderView = ScrollRegionBorderView(frame: NSRect(origin: .zero, size: borderFrame.size))
        borderWin.contentView = borderView
        borderWin.orderFrontRegardless()
        borderPanel = borderWin

        // 2. Side live preview & control HUD panel
        let panelW: CGFloat = 236
        let panelH: CGFloat = min(420, max(280, rect.height + 64))
        let screenVis = screen.visibleFrame
        let gap: CGFloat = 14

        var panelX = rect.maxX + gap
        if panelX + panelW > screenVis.maxX - 8 {
            panelX = rect.minX - gap - panelW
        }
        if panelX < screenVis.minX + 8 {
            panelX = max(screenVis.minX + 8, screenVis.maxX - panelW - 12)
        }
        var panelY = rect.maxY - panelH
        panelY = min(max(screenVis.minY + 10, panelY), screenVis.maxY - panelH - 10)

        let sideFrame = NSRect(x: panelX, y: panelY, width: panelW, height: panelH)
        let sideWin = NonActivatingHUDPanel(contentRect: sideFrame, level: .screenSaver, ignoresMouseEvents: false)
        HostedPanelContent.install(
            ScrollPreviewSidebarView(
                state: state,
                onFinish: onFinish,
                onCancel: onCancel
            ),
            in: sideWin,
            fixedSize: sideFrame.size
        )
        sideWin.orderFrontRegardless()
        sidebarPanel = sideWin
    }

    public func updatePreview(image: CGImage?, width: Int, height: Int, frameCount: Int, status: String? = nil) {
        if let image {
            state.previewImage = image
        }
        state.stitchedWidthPx = width
        state.stitchedHeightPx = height
        state.frameCount = frameCount
        if let status {
            state.statusText = status
        }
    }

    public func dismiss() {
        borderPanel?.orderOut(nil)
        borderPanel?.close()
        borderPanel = nil

        sidebarPanel?.orderOut(nil)
        sidebarPanel?.close()
        sidebarPanel = nil
    }
}

private final class ScrollRegionBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
        ctx.setStrokeColor(DarkroomTheme.nsAccentAmber.cgColor)
        ctx.setLineWidth(2.0)
        ctx.setLineDash(phase: 0, lengths: [8, 4])
        ctx.stroke(rect)
    }
}

private struct ScrollPreviewSidebarView: View {
    var state: ScrollPreviewState
    let onFinish: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(DarkroomTheme.accentAmber)
                    .frame(width: 7, height: 7)
                Text(L10n.tr("scroll.preview.title"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.textPrimary)
                Spacer()
                Text(L10n.tr("scroll.preview.frames", state.frameCount))
                    .font(DarkroomTheme.monoFont(size: 11, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.accentAmber)
            }

            // Live scrolling preview area
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 0) {
                        if let img = state.previewImage {
                            Image(decorative: img, scale: 1.0)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity)
                        }
                        Color.clear
                            .frame(height: 1)
                            .id("bottomAnchor")
                    }
                }
                .onChange(of: state.stitchedHeightPx) { _, _ in
                    proxy.scrollTo("bottomAnchor", anchor: .bottom)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DarkroomTheme.bgCanvas)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("\(state.stitchedWidthPx) × \(state.stitchedHeightPx) px")
                    .font(DarkroomTheme.monoFont(size: 11.5, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.textPrimary)
                Text(state.statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(DarkroomTheme.textSecondary)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                DarkroomSecondaryButton(L10n.tr("scroll.preview.cancel"), tint: DarkroomTheme.semanticDanger, action: onCancel)
                Spacer()
                DarkroomPrimaryButton(L10n.tr("scroll.preview.finish"), systemImage: "checkmark", accent: DarkroomTheme.semanticConfirm, action: onFinish)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .fill(DarkroomTheme.surfacePanel.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
        )
    }
}
