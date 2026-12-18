import AppKit
import SwiftUI

/// Direction B (精密暗房 · 工业取景标尺风) design tokens.
public enum DarkroomTheme {
    // MARK: - Hex Color Palette
    public static let bgCanvasHex = 0x141312
    public static let surfacePanelHex = 0x1D1B1A
    public static let surfaceRaisedHex = 0x292624
    public static let surfacePressedHex = 0x332F2C
    public static let borderHairlineHex = 0x383430

    public static let accentAmberHex = 0xF59E0B
    public static let textPrimaryHex = 0xF5F2EB
    public static let textSecondaryHex = 0xA69F95
    public static let textMutedHex = 0x6E6860

    public static let semanticConfirmHex = 0x22C55E
    public static let semanticDangerHex = 0xEF4444
    public static let semanticInfoHex = 0x3B82F6

    // MARK: - SwiftUI Colors
    public static let bgCanvas = Color(hex: bgCanvasHex)
    public static let surfacePanel = Color(hex: surfacePanelHex)
    public static let surfaceRaised = Color(hex: surfaceRaisedHex)
    public static let surfacePressed = Color(hex: surfacePressedHex)
    public static let borderHairline = Color(hex: borderHairlineHex)
    public static let borderSubtle = Color(red: 1.0, green: 250.0 / 255.0, blue: 240.0 / 255.0, opacity: 0.08)

    public static let accentAmber = Color(hex: accentAmberHex)
    public static let accentAmberSoft = Color(red: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0, opacity: 0.16)
    public static let textPrimary = Color(hex: textPrimaryHex)
    public static let textSecondary = Color(hex: textSecondaryHex)
    public static let textMuted = Color(hex: textMutedHex)

    public static let semanticConfirm = Color(hex: semanticConfirmHex)
    public static let semanticConfirmSoft = Color(red: 34.0 / 255.0, green: 197.0 / 255.0, blue: 94.0 / 255.0, opacity: 0.16)
    public static let semanticDanger = Color(hex: semanticDangerHex)
    public static let semanticDangerSoft = Color(red: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0, opacity: 0.16)
    public static let semanticInfo = Color(hex: semanticInfoHex)

    // MARK: - NSColors
    public static let nsBgCanvas = NSColor(hex: bgCanvasHex)
    public static let nsSurfacePanel = NSColor(hex: surfacePanelHex)
    public static let nsSurfaceRaised = NSColor(hex: surfaceRaisedHex)
    public static let nsBorderHairline = NSColor(hex: borderHairlineHex)
    public static let nsBorderSubtle = NSColor(srgbRed: 1.0, green: 250.0 / 255.0, blue: 240.0 / 255.0, alpha: 0.08)

    public static let nsAccentAmber = NSColor(hex: accentAmberHex)
    public static let nsAccentAmberSoft = NSColor(srgbRed: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0, alpha: 0.16)
    public static let nsTextPrimary = NSColor(hex: textPrimaryHex)
    public static let nsTextSecondary = NSColor(hex: textSecondaryHex)
    public static let nsTextMuted = NSColor(hex: textMutedHex)

    public static let nsSemanticConfirm = NSColor(hex: semanticConfirmHex)
    public static let nsSemanticDanger = NSColor(hex: semanticDangerHex)
    public static let nsScrimOverlay = NSColor(srgbRed: 10.0 / 255.0, green: 9.0 / 255.0, blue: 8.0 / 255.0, alpha: 0.46)
    public static let nsRecordingScrim = NSColor(srgbRed: 10.0 / 255.0, green: 9.0 / 255.0, blue: 8.0 / 255.0, alpha: 0.34)

    // MARK: - Geometry & Radii
    public static let panelRadius: CGFloat = 6
    public static let buttonRadius: CGFloat = 4
    public static let badgeRadius: CGFloat = 3

    // MARK: - Typography
    public static func monoFont(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced).monospacedDigit()
    }

    public static func nsMonoFont(size: CGFloat, weight: NSFont.Weight = .medium) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}

public extension Color {
    init(hex: Int, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public extension NSColor {
    convenience init(hex: Int, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}
