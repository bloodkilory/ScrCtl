import Foundation
import Observation

@MainActor
@Observable
public final class AppSettings {
    private enum Keys {
        static let shortcuts = "scrctl.shortcuts.v1"
        static let recordingQuality = "scrctl.recording.quality.v1"
        static let recordingOutputFormat = "scrctl.recording.outputFormat.v1"
        static let gifMaxDurationSeconds = "scrctl.recording.gifMaxDuration.v1"
        static let recordSystemAudio = "scrctl.recording.systemAudio.v1"
        static let screenshotDir = "scrctl.save.screenshotDir.v1"
        static let recordingDir = "scrctl.save.recordingDir.v1"
        static let hasCompletedOnboarding = "scrctl.onboarding.completed.v1"
    }

    public var shortcuts: [CaptureAction: KeyCombo] {
        didSet { saveShortcuts() }
    }

    public var recordingQuality: RecordingQualityPreset {
        didSet { UserDefaults.standard.set(recordingQuality.rawValue, forKey: Keys.recordingQuality) }
    }

    public var recordingOutputFormat: RecordingOutputFormat {
        didSet { UserDefaults.standard.set(recordingOutputFormat.rawValue, forKey: Keys.recordingOutputFormat) }
    }

    public var gifMaxDurationSeconds: Int {
        didSet {
            let normalized = max(5, gifMaxDurationSeconds)
            UserDefaults.standard.set(normalized, forKey: Keys.gifMaxDurationSeconds)
        }
    }

    public var recordSystemAudio: Bool {
        didSet { UserDefaults.standard.set(recordSystemAudio, forKey: Keys.recordSystemAudio) }
    }

    public var screenshotDirectoryURL: URL {
        didSet { UserDefaults.standard.set(screenshotDirectoryURL.path, forKey: Keys.screenshotDir) }
    }

    public var recordingDirectoryURL: URL {
        didSet { UserDefaults.standard.set(recordingDirectoryURL.path, forKey: Keys.recordingDir) }
    }

    public var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    public init() {
        if let data = UserDefaults.standard.data(forKey: Keys.shortcuts),
           let decoded = try? JSONDecoder().decode([String: KeyCombo].self, from: data) {
            var loaded = KeyCombo.defaultMap()
            for (raw, combo) in decoded {
                if let action = CaptureAction(rawValue: raw), combo.isValidShortcut {
                    loaded[action] = combo
                }
            }
            self.shortcuts = loaded
        } else {
            self.shortcuts = KeyCombo.defaultMap()
        }

        if let qualityRaw = UserDefaults.standard.string(forKey: Keys.recordingQuality),
           let preset = RecordingQualityPreset(rawValue: qualityRaw) {
            self.recordingQuality = preset
        } else {
            self.recordingQuality = .socialBalanced
        }

        if let formatRaw = UserDefaults.standard.string(forKey: Keys.recordingOutputFormat),
           let format = RecordingOutputFormat(rawValue: formatRaw) {
            self.recordingOutputFormat = format
        } else {
            self.recordingOutputFormat = .mp4
        }

        let savedMax = UserDefaults.standard.integer(forKey: Keys.gifMaxDurationSeconds)
        self.gifMaxDurationSeconds = savedMax >= 5 ? savedMax : 30

        if UserDefaults.standard.object(forKey: Keys.recordSystemAudio) != nil {
            self.recordSystemAudio = UserDefaults.standard.bool(forKey: Keys.recordSystemAudio)
        } else {
            self.recordSystemAudio = true
        }

        if let sPath = UserDefaults.standard.string(forKey: Keys.screenshotDir), !sPath.isEmpty {
            self.screenshotDirectoryURL = URL(fileURLWithPath: sPath, isDirectory: true)
        } else {
            self.screenshotDirectoryURL = FileSaveService.defaultScreenshotDirectory
        }

        if let rPath = UserDefaults.standard.string(forKey: Keys.recordingDir), !rPath.isEmpty {
            self.recordingDirectoryURL = URL(fileURLWithPath: rPath, isDirectory: true)
        } else {
            self.recordingDirectoryURL = FileSaveService.defaultRecordingDirectory
        }

        self.hasCompletedOnboarding = UserDefaults.standard.bool(forKey: Keys.hasCompletedOnboarding)
    }

    public func combo(for action: CaptureAction) -> KeyCombo {
        shortcuts[action] ?? action.defaultCombo
    }

    public func resetShortcutsToDefaults() {
        shortcuts = KeyCombo.defaultMap()
    }

    private func saveShortcuts() {
        var rawDict: [String: KeyCombo] = [:]
        for (action, combo) in shortcuts {
            rawDict[action.rawValue] = combo
        }
        if let data = try? JSONEncoder().encode(rawDict) {
            UserDefaults.standard.set(data, forKey: Keys.shortcuts)
        }
    }
}
