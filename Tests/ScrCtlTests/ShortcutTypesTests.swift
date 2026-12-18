import Carbon
import Foundation
import Testing
@testable import ScrCtl

struct ShortcutTypesTests {
    @Test func defaultShortcutsMatchUserSpecification() {
        let defaults = KeyCombo.defaultMap()
        #expect(defaults[.regionScreenshot]?.displayString == "⇧⌘A")
        #expect(defaults[.windowScreenshot]?.displayString == "⇧⌘W")
        #expect(defaults[.regionRecording]?.displayString == "⇧⌘D")
        #expect(defaults[.windowRecording]?.displayString == "⇧⌘Z")

        #expect(defaults[.regionScreenshot]?.keyCode == UInt32(kVK_ANSI_A))
        #expect(defaults[.windowScreenshot]?.keyCode == UInt32(kVK_ANSI_W))
        #expect(defaults[.regionRecording]?.keyCode == UInt32(kVK_ANSI_D))
        #expect(defaults[.windowRecording]?.keyCode == UInt32(kVK_ANSI_Z))
    }

    @Test func jsonRoundTripPreservesCombo() throws {
        let original = KeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: [.command, .option])
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(KeyCombo.self, from: data)
        #expect(decoded == original)
        #expect(decoded.displayString == "⌥⌘S")
    }

    @Test func conflictDetectionCatchesDuplicateAcrossActions() {
        let map = KeyCombo.defaultMap()
        let duplicateOfWindowShot = KeyCombo(keyCode: UInt32(kVK_ANSI_W), modifiers: [.command, .shift])

        let conflict = KeyCombo.findConflict(
            for: duplicateOfWindowShot,
            in: map,
            excluding: .regionRecording
        )
        #expect(conflict == .windowScreenshot)

        let noSelfConflict = KeyCombo.findConflict(
            for: duplicateOfWindowShot,
            in: map,
            excluding: .windowScreenshot
        )
        #expect(noSelfConflict == nil)
    }
}
