import AppKit
import Carbon
import Foundation

public enum CaptureAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case regionScreenshot
    case windowScreenshot
    case regionRecording
    case windowRecording

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .regionScreenshot: return L10n.tr("action.regionScreenshot.title")
        case .windowScreenshot: return L10n.tr("action.windowScreenshot.title")
        case .regionRecording: return L10n.tr("action.regionRecording.title")
        case .windowRecording: return L10n.tr("action.windowRecording.title")
        }
    }

    public var subtitle: String {
        switch self {
        case .regionScreenshot: return L10n.tr("action.regionScreenshot.subtitle")
        case .windowScreenshot: return L10n.tr("action.windowScreenshot.subtitle")
        case .regionRecording: return L10n.tr("action.regionRecording.subtitle")
        case .windowRecording: return L10n.tr("action.windowRecording.subtitle")
        }
    }

    public var systemImage: String {
        switch self {
        case .regionScreenshot: return "viewfinder"
        case .windowScreenshot: return "macwindow"
        case .regionRecording: return "record.circle"
        case .windowRecording: return "macwindow.on.rectangle"
        }
    }

    public var defaultCombo: KeyCombo {
        switch self {
        case .regionScreenshot:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: [.command, .shift])
        case .windowScreenshot:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_W), modifiers: [.command, .shift])
        case .regionRecording:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_D), modifiers: [.command, .shift])
        case .windowRecording:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_Z), modifiers: [.command, .shift])
        }
    }

    public var hotKeyID: UInt32 {
        switch self {
        case .regionScreenshot: return 1
        case .windowScreenshot: return 2
        case .regionRecording: return 3
        case .windowRecording: return 4
        }
    }
}

public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let shift = KeyModifiers(rawValue: 1 << 1)
    public static let option = KeyModifiers(rawValue: 1 << 2)
    public static let control = KeyModifiers(rawValue: 1 << 3)

    public init(nsFlags: NSEvent.ModifierFlags) {
        var result: KeyModifiers = []
        if nsFlags.contains(.command) { result.insert(.command) }
        if nsFlags.contains(.shift) { result.insert(.shift) }
        if nsFlags.contains(.option) { result.insert(.option) }
        if nsFlags.contains(.control) { result.insert(.control) }
        self = result
    }

    public var carbonFlags: UInt32 {
        var flags: UInt32 = 0
        if contains(.command) { flags |= UInt32(cmdKey) }
        if contains(.shift) { flags |= UInt32(shiftKey) }
        if contains(.option) { flags |= UInt32(optionKey) }
        if contains(.control) { flags |= UInt32(controlKey) }
        return flags
    }

    public var nsFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.command) { flags.insert(.command) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.option) { flags.insert(.option) }
        if contains(.control) { flags.insert(.control) }
        return flags
    }

    public var glyphString: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

public struct KeyCombo: Equatable, Hashable, Codable, Sendable {
    public var keyCode: UInt32
    public var modifiers: KeyModifiers

    public init(keyCode: UInt32, modifiers: KeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var displayString: String {
        "\(modifiers.glyphString)\(KeyCodeMap.symbol(for: keyCode))"
    }

    /// NSMenuItem `keyEquivalent` string (e.g. `"a"`, `"w"`).
    public var menuKeyEquivalent: String {
        KeyCodeMap.menuEquivalent(for: keyCode)
    }

    public var isValidShortcut: Bool {
        !modifiers.isEmpty && !KeyCodeMap.isModifierOnly(keyCode: keyCode)
    }

    public static func defaultMap() -> [CaptureAction: KeyCombo] {
        var map: [CaptureAction: KeyCombo] = [:]
        for action in CaptureAction.allCases {
            map[action] = action.defaultCombo
        }
        return map
    }

    public static func findConflict(
        for candidate: KeyCombo,
        in map: [CaptureAction: KeyCombo],
        excluding action: CaptureAction
    ) -> CaptureAction? {
        for (otherAction, combo) in map where otherAction != action {
            if combo == candidate {
                return otherAction
            }
        }
        return nil
    }
}

public enum KeyCodeMap {
    public static func isModifierOnly(keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift,
             kVK_Option, kVK_RightOption, kVK_Control, kVK_RightControl,
             kVK_CapsLock, kVK_Function:
            return true
        default:
            return false
        }
    }

    public static func symbol(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key(\(keyCode))"
        }
    }

    public static func menuEquivalent(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "a"
        case kVK_ANSI_B: return "b"
        case kVK_ANSI_C: return "c"
        case kVK_ANSI_D: return "d"
        case kVK_ANSI_E: return "e"
        case kVK_ANSI_F: return "f"
        case kVK_ANSI_G: return "g"
        case kVK_ANSI_H: return "h"
        case kVK_ANSI_I: return "i"
        case kVK_ANSI_J: return "j"
        case kVK_ANSI_K: return "k"
        case kVK_ANSI_L: return "l"
        case kVK_ANSI_M: return "m"
        case kVK_ANSI_N: return "n"
        case kVK_ANSI_O: return "o"
        case kVK_ANSI_P: return "p"
        case kVK_ANSI_Q: return "q"
        case kVK_ANSI_R: return "r"
        case kVK_ANSI_S: return "s"
        case kVK_ANSI_T: return "t"
        case kVK_ANSI_U: return "u"
        case kVK_ANSI_V: return "v"
        case kVK_ANSI_W: return "w"
        case kVK_ANSI_X: return "x"
        case kVK_ANSI_Y: return "y"
        case kVK_ANSI_Z: return "z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return " "
        default: return ""
        }
    }
}
