import SwiftUI

public struct DarkroomCard<Content: View>: View {
    private let padding: CGFloat
    private let content: () -> Content

    public init(padding: CGFloat = 14, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    public var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                    .fill(DarkroomTheme.surfacePanel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                    .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
            )
    }
}

public struct HairlineDivider: View {
    public enum Axis {
        case horizontal
        case vertical
    }

    private let axis: Axis
    private let length: CGFloat?

    public init(_ axis: Axis = .horizontal, length: CGFloat? = nil) {
        self.axis = axis
        self.length = length
    }

    public var body: some View {
        switch axis {
        case .horizontal:
            Rectangle()
                .fill(DarkroomTheme.borderHairline)
                .frame(height: 1)
        case .vertical:
            Rectangle()
                .fill(DarkroomTheme.borderHairline)
                .frame(width: 1, height: length)
        }
    }
}

public struct KeycapBadge: View {
    private let text: String
    private let highlighted: Bool

    public init(_ text: String, highlighted: Bool = false) {
        self.text = text
        self.highlighted = highlighted
    }

    public var body: some View {
        Text(text)
            .font(DarkroomTheme.monoFont(size: 12, weight: .semibold))
            .foregroundStyle(highlighted ? DarkroomTheme.accentAmber : DarkroomTheme.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: DarkroomTheme.badgeRadius, style: .continuous)
                    .fill(highlighted ? DarkroomTheme.accentAmberSoft : DarkroomTheme.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DarkroomTheme.badgeRadius, style: .continuous)
                    .strokeBorder(highlighted ? DarkroomTheme.accentAmber.opacity(0.65) : DarkroomTheme.borderHairline, lineWidth: 1)
            )
    }
}

public struct DarkroomPrimaryButton: View {
    private let title: String
    private let systemImage: String?
    private let accent: Color
    private let isEnabled: Bool
    private let action: () -> Void

    public init(
        _ title: String,
        systemImage: String? = nil,
        accent: Color = DarkroomTheme.accentAmber,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.accent = accent
        self.isEnabled = isEnabled
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(isEnabled ? Color(hex: 0x141312) : DarkroomTheme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                    .fill(isEnabled ? accent : DarkroomTheme.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                    .strokeBorder(isEnabled ? .clear : DarkroomTheme.borderHairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

public struct DarkroomSecondaryButton: View {
    private let title: String
    private let systemImage: String?
    private let tint: Color
    private let action: () -> Void

    public init(
        _ title: String,
        systemImage: String? = nil,
        tint: Color = DarkroomTheme.textPrimary,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                    .fill(DarkroomTheme.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                    .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

public struct DarkroomToolbarIconButton: View {
    private let systemName: String
    private let tooltip: String
    private let isSelected: Bool
    private let isEnabled: Bool
    private let tint: Color?
    private let size: CGFloat
    private let action: () -> Void

    @State private var isHovered = false

    public init(
        systemName: String,
        tooltip: String,
        isSelected: Bool = false,
        isEnabled: Bool = true,
        tint: Color? = nil,
        size: CGFloat = 28,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.tooltip = tooltip
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.tint = tint
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button {
            DarkroomTooltipController.shared.hideImmediately()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(iconColor)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                        .fill(backgroundColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { isHovered = $0 }
        .darkroomTooltip(tooltip)
    }

    private var iconColor: Color {
        if !isEnabled { return DarkroomTheme.textMuted.opacity(0.45) }
        if isSelected { return DarkroomTheme.accentAmber }
        if let tint { return tint }
        return DarkroomTheme.textPrimary
    }

    private var backgroundColor: Color {
        if isSelected { return DarkroomTheme.accentAmberSoft }
        if isHovered && isEnabled { return DarkroomTheme.surfaceRaised }
        return .clear
    }

    private var borderColor: Color {
        if isSelected { return DarkroomTheme.accentAmber.opacity(0.75) }
        return .clear
    }
}

public struct ViewfinderLogoMark: View {
    public var size: CGFloat = 28

    public init(size: CGFloat = 28) {
        self.size = size
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(DarkroomTheme.surfaceRaised)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .strokeBorder(DarkroomTheme.borderHairline, lineWidth: 1)
                )

            Canvas { ctx, canvasSize in
                let pad = canvasSize.width * 0.23
                let rect = CGRect(
                    x: pad,
                    y: pad,
                    width: canvasSize.width - pad * 2,
                    height: canvasSize.height - pad * 2
                )
                let leg = rect.width * 0.30
                var brackets = Path()
                // Top-left
                brackets.move(to: CGPoint(x: rect.minX, y: rect.minY + leg))
                brackets.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
                brackets.addLine(to: CGPoint(x: rect.minX + leg, y: rect.minY))
                // Top-right
                brackets.move(to: CGPoint(x: rect.maxX - leg, y: rect.minY))
                brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + leg))
                // Bottom-left
                brackets.move(to: CGPoint(x: rect.minX, y: rect.maxY - leg))
                brackets.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                brackets.addLine(to: CGPoint(x: rect.minX + leg, y: rect.maxY))
                // Bottom-right
                brackets.move(to: CGPoint(x: rect.maxX - leg, y: rect.maxY))
                brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - leg))

                ctx.stroke(
                    brackets,
                    with: .color(DarkroomTheme.textPrimary),
                    style: StrokeStyle(lineWidth: max(1.4, size * 0.065), lineCap: .round, lineJoin: .round)
                )

                let innerSize = rect.width * 0.44
                let innerRect = CGRect(
                    x: canvasSize.width / 2 - innerSize / 2,
                    y: canvasSize.height / 2 - innerSize / 2,
                    width: innerSize,
                    height: innerSize
                )
                ctx.stroke(
                    Path(roundedRect: innerRect, cornerRadius: 1.5),
                    with: .color(DarkroomTheme.accentAmber),
                    style: StrokeStyle(lineWidth: max(1.2, size * 0.052))
                )

                let dotR = max(1.4, size * 0.05)
                let dotRect = CGRect(
                    x: rect.maxX - rect.width * 0.16 - dotR,
                    y: rect.minY + rect.height * 0.16 - dotR,
                    width: dotR * 2,
                    height: dotR * 2
                )
                ctx.fill(Path(ellipseIn: dotRect), with: .color(DarkroomTheme.semanticDanger))
            }
        }
        .frame(width: size, height: size)
    }
}
