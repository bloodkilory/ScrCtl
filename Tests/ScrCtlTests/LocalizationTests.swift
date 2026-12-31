import Foundation
import Testing
@testable import ScrCtl

@Suite("Bilingual Localization Tests", .serialized)
struct LocalizationTests {

    @Test("Both en.lproj and zh-Hans.lproj bundles exist with full key parity")
    func localizationTablesHaveCompleteParity() throws {
        let enURL = try #require(Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: "en"))
        let zhURL = try #require(Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: "zh-Hans"))

        let enDict = try #require(NSDictionary(contentsOf: enURL) as? [String: String])
        let zhDict = try #require(NSDictionary(contentsOf: zhURL) as? [String: String])

        #expect(enDict.count >= 250)
        #expect(Set(enDict.keys) == Set(zhDict.keys))

        for (key, value) in enDict {
            #expect(!value.isEmpty, "Empty English value for \(key)")
            let hasCJK = value.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            #expect(!hasCJK, "Unexpected CJK characters in English value for \(key): \(value)")
        }
    }

    @Test("Runtime UI models switch cleanly between English and Simplified Chinese")
    func runtimeSwitchingWorksForCoreModels() {
        defer { L10n.overrideLanguage = nil }

        L10n.overrideLanguage = "en"
        #expect(AnnotationTool.rectangle.title == "Rectangle")
        #expect(AnnotationTool.signature.title == "Signature")
        #expect(AnnotationColor.palette[0].name == "Crimson")
        #expect(RecordingQualityPreset.socialBalanced.title == "1080p Social")
        #expect(RecordingQualityPreset.highDefinition.title == "1440p HD")
        #expect(PermissionKind.screenRecording.title == "Screen Recording")
        #expect(CaptureAction.regionScreenshot.title == "Region Screenshot")
        #expect(CropAspectRatio.free.title == "Free")
        #expect(
            DarkroomTooltipSpec.parse(L10n.tr("toolbar.copyAllText"))
                == DarkroomTooltipSpec(title: "Copy All Text", shortcut: "⇧⌘C")
        )
        #expect(
            DarkroomTooltipSpec.parse(L10n.tr("toolbar.saveOriginal"))
                == DarkroomTooltipSpec(title: "Save Original", shortcut: "⌘S")
        )

        L10n.overrideLanguage = "zh-Hans"
        #expect(AnnotationTool.rectangle.title == "矩形")
        #expect(AnnotationTool.signature.title == "签名")
        #expect(AnnotationColor.palette[0].name == "朱红")
        #expect(RecordingQualityPreset.socialBalanced.title == "社交标准")
        #expect(RecordingQualityPreset.highDefinition.title == "高清画质")
        #expect(PermissionKind.screenRecording.title == "屏幕录制")
        #expect(CaptureAction.regionScreenshot.title == "范围截图")
        #expect(CropAspectRatio.free.title == "自由")
        #expect(
            DarkroomTooltipSpec.parse(L10n.tr("toolbar.copyAllText"))
                == DarkroomTooltipSpec(title: "复制全部文字", shortcut: "⇧⌘C")
        )
    }
}
