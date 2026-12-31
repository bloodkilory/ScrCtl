import AppKit

@MainActor
public final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let settings: AppSettings
    private let launchManager: LaunchAtLoginManager

    private var isRecording = false
    private var recordingElapsed = 0

    private var onTriggerAction: ((CaptureAction) -> Void)?
    private var onOpenImageFiles: (() -> Void)?
    private var onStopRecording: (() -> Void)?
    private var onDiscardRecording: (() -> Void)?
    private var onOpenSettings: (() -> Void)?
    private var onOpenPermissions: (() -> Void)?
    private var onQuit: (() -> Void)?

    public init(
        settings: AppSettings,
        launchManager: LaunchAtLoginManager,
        onTriggerAction: @escaping (CaptureAction) -> Void,
        onOpenImageFiles: @escaping () -> Void = {},
        onStopRecording: @escaping () -> Void,
        onDiscardRecording: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onOpenPermissions: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.settings = settings
        self.launchManager = launchManager
        self.onTriggerAction = onTriggerAction
        self.onOpenImageFiles = onOpenImageFiles
        self.onStopRecording = onStopRecording
        self.onDiscardRecording = onDiscardRecording
        self.onOpenSettings = onOpenSettings
        self.onOpenPermissions = onOpenPermissions
        self.onQuit = onQuit
        super.init()

        updateAppearance()
        rebuildMenu()
    }

    public func updateRecordingState(isRecording: Bool, elapsedSeconds: Int) {
        self.isRecording = isRecording
        self.recordingElapsed = elapsedSeconds
        updateAppearance()
        rebuildMenu()
    }

    public func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if isRecording {
            let mins = recordingElapsed / 60
            let secs = recordingElapsed % 60
            let timeStr = String(format: "%02d:%02d", mins, secs)
            let stopItem = NSMenuItem(
                title: L10n.tr("statusbar.stopRecording", timeStr),
                action: #selector(handleStopRecording),
                keyEquivalent: ""
            )
            stopItem.target = self
            menu.addItem(stopItem)

            let discardItem = NSMenuItem(
                title: L10n.tr("statusbar.cancelRecording"),
                action: #selector(handleDiscardRecording),
                keyEquivalent: ""
            )
            discardItem.target = self
            menu.addItem(discardItem)
            menu.addItem(.separator())
        }

        for action in CaptureAction.allCases {
            let combo = settings.combo(for: action)
            let item = NSMenuItem(
                title: "\(action.title)   (\(combo.displayString))",
                action: #selector(handleActionItem(_:)),
                keyEquivalent: combo.menuKeyEquivalent
            )
            item.keyEquivalentModifierMask = combo.modifiers.nsFlags
            item.representedObject = action.rawValue
            item.target = self
            item.isEnabled = !isRecording
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let openImageItem = NSMenuItem(
            title: L10n.tr("statusbar.openImage"),
            action: #selector(handleOpenImageFiles),
            keyEquivalent: "o"
        )
        openImageItem.target = self
        menu.addItem(openImageItem)

        menu.addItem(.separator())

        let loginItem = NSMenuItem(
            title: L10n.tr("statusbar.launchAtLogin"),
            action: #selector(handleToggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = launchManager.isEnabled ? .on : .off
        menu.addItem(loginItem)

        let permItem = NSMenuItem(
            title: L10n.tr("statusbar.permissions"),
            action: #selector(handleOpenPermissions),
            keyEquivalent: ""
        )
        permItem.target = self
        menu.addItem(permItem)

        let settingsItem = NSMenuItem(
            title: L10n.tr("statusbar.preferences"),
            action: #selector(handleOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.tr("statusbar.quit"),
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func updateAppearance() {
        guard let button = statusItem.button else { return }
        if isRecording {
            button.image = MenuBarIcon.recordingIcon()
            button.imagePosition = .imageLeading
            let mins = recordingElapsed / 60
            let secs = recordingElapsed % 60
            button.title = String(format: " %02d:%02d", mins, secs)
            button.toolTip = L10n.tr("statusbar.tooltip.recording")
        } else {
            button.image = MenuBarIcon.idleTemplateIcon()
            button.imagePosition = .imageOnly
            button.title = ""
            button.toolTip = L10n.tr("statusbar.tooltip.idle")
        }
    }

    @objc private func handleActionItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = CaptureAction(rawValue: raw) else { return }
        onTriggerAction?(action)
    }

    @objc private func handleOpenImageFiles() {
        onOpenImageFiles?()
    }

    @objc private func handleStopRecording() {
        onStopRecording?()
    }

    @objc private func handleDiscardRecording() {
        onDiscardRecording?()
    }

    @objc private func handleToggleLaunchAtLogin() {
        _ = launchManager.setEnabled(!launchManager.isEnabled)
        rebuildMenu()
    }

    @objc private func handleOpenPermissions() {
        onOpenPermissions?()
    }

    @objc private func handleOpenSettings() {
        onOpenSettings?()
    }

    @objc private func handleQuit() {
        onQuit?()
    }
}
