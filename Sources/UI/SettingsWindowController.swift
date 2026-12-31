import AppKit
import Carbon
import SwiftUI

@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settings: AppSettings
    private let shortcutManager: ShortcutManager
    private let permissionManager: PermissionManager
    private let launchManager: LaunchAtLoginManager
    private let onShortcutsUpdated: () -> Void
    private let onOpenOnboarding: () -> Void

    public init(
        settings: AppSettings,
        shortcutManager: ShortcutManager,
        permissionManager: PermissionManager,
        launchManager: LaunchAtLoginManager,
        onShortcutsUpdated: @escaping () -> Void,
        onOpenOnboarding: @escaping () -> Void
    ) {
        self.settings = settings
        self.shortcutManager = shortcutManager
        self.permissionManager = permissionManager
        self.launchManager = launchManager
        self.onShortcutsUpdated = onShortcutsUpdated
        self.onOpenOnboarding = onOpenOnboarding
        super.init()
    }

    public func present() {
        permissionManager.refresh()
        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let root = SettingsRootView(
            settings: settings,
            shortcutManager: shortcutManager,
            permissionManager: permissionManager,
            launchManager: launchManager,
            onShortcutsUpdated: onShortcutsUpdated,
            onOpenOnboarding: onOpenOnboarding
        )

        let hostingController = NSHostingController(rootView: root)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 690, height: 470),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.tr("settings.windowTitle")
        win.titlebarAppearsTransparent = true
        win.backgroundColor = DarkroomTheme.nsBgCanvas
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentViewController = hostingController
        win.setContentSize(NSSize(width: 690, height: 470))
        win.center()

        window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        onShortcutsUpdated()
        window = nil
    }
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case shortcuts
    case recordingAndFiles
    case permissionsAndStartup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shortcuts: return L10n.tr("settings.tab.shortcuts")
        case .recordingAndFiles: return L10n.tr("settings.tab.recording")
        case .permissionsAndStartup: return L10n.tr("settings.tab.permissions")
        }
    }

    var systemImage: String {
        switch self {
        case .shortcuts: return "command.square"
        case .recordingAndFiles: return "record.circle"
        case .permissionsAndStartup: return "checkmark.shield"
        }
    }
}

private struct SettingsRootView: View {
    @Bindable var settings: AppSettings
    let shortcutManager: ShortcutManager
    @Bindable var permissionManager: PermissionManager
    let launchManager: LaunchAtLoginManager
    let onShortcutsUpdated: () -> Void
    let onOpenOnboarding: () -> Void

    @State private var selectedTab: SettingsTab = .shortcuts
    @State private var recordingAction: CaptureAction?
    @State private var conflictWarning: String?

    var body: some View {
        HStack(spacing: 0) {
            // Sidebar
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 9) {
                    ViewfinderLogoMark(size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("ScrCtl")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(DarkroomTheme.textPrimary)
                        Text("Darkroom 1.0")
                            .font(DarkroomTheme.monoFont(size: 10.5, weight: .regular))
                            .foregroundStyle(DarkroomTheme.textMuted)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 26)
                .padding(.bottom, 14)

                ForEach(SettingsTab.allCases) { tab in
                    let active = selectedTab == tab
                    Button {
                        selectedTab = tab
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 13, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? DarkroomTheme.accentAmber : DarkroomTheme.textSecondary)
                                .frame(width: 18)
                            Text(tab.title)
                                .font(.system(size: 13, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? DarkroomTheme.textPrimary : DarkroomTheme.textSecondary)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                                .fill(active ? DarkroomTheme.accentAmberSoft : .clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DarkroomTheme.buttonRadius, style: .continuous)
                                .strokeBorder(active ? DarkroomTheme.accentAmber.opacity(0.45) : .clear, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(width: 174)
            .background(DarkroomTheme.bgCanvas)

            HairlineDivider(.vertical)

            // Detail Pane
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .shortcuts:
                        shortcutsTab
                    case .recordingAndFiles:
                        recordingAndFilesTab
                    case .permissionsAndStartup:
                        permissionsAndStartupTab
                    }
                }
                .padding(22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DarkroomTheme.surfacePanel.opacity(0.45))
        }
        .frame(width: 690, height: 470)
        .background(DarkroomTheme.bgCanvas)
    }

    // MARK: - Tab 1: Shortcuts

    private var shortcutsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.tr("settings.shortcuts.heading"))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(DarkroomTheme.textPrimary)
                    Text(L10n.tr("settings.shortcuts.subheading"))
                        .font(.system(size: 12))
                        .foregroundStyle(DarkroomTheme.textSecondary)
                }
                Spacer()
                DarkroomSecondaryButton(L10n.tr("settings.shortcuts.reset")) {
                    settings.resetShortcutsToDefaults()
                    conflictWarning = nil
                    onShortcutsUpdated()
                }
            }

            if let conflictWarning {
                DarkroomCard(padding: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DarkroomTheme.accentAmber)
                        Text(conflictWarning)
                            .font(.system(size: 12))
                            .foregroundStyle(DarkroomTheme.textPrimary)
                    }
                }
            }

            VStack(spacing: 8) {
                ForEach(CaptureAction.allCases) { action in
                    DarkroomCard(padding: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: action.systemImage)
                                .font(.system(size: 15))
                                .foregroundStyle(DarkroomTheme.accentAmber)
                                .frame(width: 24)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(action.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(DarkroomTheme.textPrimary)
                                Text(action.subtitle)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(DarkroomTheme.textSecondary)
                            }

                            Spacer()

                            ShortcutRecorderControl(
                                combo: settings.combo(for: action),
                                isRecording: recordingAction == action,
                                onBeginRecording: {
                                    recordingAction = action
                                    conflictWarning = nil
                                    shortcutManager.suspendActionsForRecording()
                                },
                                onFinishCombo: { newCombo in
                                    recordingAction = nil
                                    if let newCombo {
                                        if let conflict = KeyCombo.findConflict(for: newCombo, in: settings.shortcuts, excluding: action) {
                                            conflictWarning = L10n.tr("settings.shortcuts.conflict", newCombo.displayString, conflict.title)
                                        } else {
                                            settings.shortcuts[action] = newCombo
                                            conflictWarning = nil
                                        }
                                    }
                                    onShortcutsUpdated()
                                }
                            )
                        }
                    }
                }
            }

            Text(L10n.tr("settings.shortcuts.tip"))
                .font(.system(size: 11.5))
                .foregroundStyle(DarkroomTheme.textMuted)
        }
    }

    // MARK: - Tab 2: Recording & Files

    private var recordingAndFilesTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.tr("settings.recording.heading"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DarkroomTheme.textPrimary)

            DarkroomCard(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(RecordingQualityPreset.allCases) { preset in
                        let selected = settings.recordingQuality == preset
                        Button {
                            settings.recordingQuality = preset
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(selected ? DarkroomTheme.accentAmber : DarkroomTheme.textMuted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(DarkroomTheme.textPrimary)
                                    Text(preset.detailLabel)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(DarkroomTheme.textSecondary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    HairlineDivider(.horizontal)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tr("settings.recording.defaultFormat"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(DarkroomTheme.textPrimary)
                            Text(settings.recordingOutputFormat.detailLabel)
                                .font(.system(size: 11.5))
                                .foregroundStyle(DarkroomTheme.textSecondary)
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(RecordingOutputFormat.allCases) { format in
                                let selected = settings.recordingOutputFormat == format
                                Button {
                                    settings.recordingOutputFormat = format
                                } label: {
                                    Text(format.title)
                                        .font(DarkroomTheme.monoFont(size: 11.5, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? DarkroomTheme.accentAmber : DarkroomTheme.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(selected ? DarkroomTheme.accentAmberSoft : DarkroomTheme.surfaceRaised)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .strokeBorder(selected ? DarkroomTheme.accentAmber.opacity(0.6) : DarkroomTheme.borderHairline, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L10n.tr("settings.recording.gifLimit"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(DarkroomTheme.textPrimary)
                            Spacer()
                            HStack(spacing: 4) {
                                ForEach([15, 30, 60], id: \.self) { seconds in
                                    let selected = settings.gifMaxDurationSeconds == seconds
                                    Button {
                                        settings.gifMaxDurationSeconds = seconds
                                    } label: {
                                        Text(L10n.tr("settings.recording.seconds", seconds))
                                            .font(DarkroomTheme.monoFont(size: 11.5, weight: selected ? .semibold : .medium))
                                            .foregroundStyle(selected ? DarkroomTheme.accentAmber : DarkroomTheme.textSecondary)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .background(
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .fill(selected ? DarkroomTheme.accentAmberSoft : DarkroomTheme.surfaceRaised)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .strokeBorder(selected ? DarkroomTheme.accentAmber.opacity(0.6) : DarkroomTheme.borderHairline, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        Text(L10n.tr("settings.recording.gifNote"))
                            .font(.system(size: 11))
                            .foregroundStyle(DarkroomTheme.textMuted)
                    }

                    HairlineDivider(.horizontal)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tr("settings.recording.systemAudio"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(DarkroomTheme.textPrimary)
                            Text(L10n.tr("settings.recording.systemAudioDesc"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(DarkroomTheme.textSecondary)
                        }
                        Spacer()
                        Toggle("", isOn: $settings.recordSystemAudio)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(DarkroomTheme.accentAmber)
                    }
                }
            }

            Text(L10n.tr("settings.files.heading"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DarkroomTheme.textPrimary)
                .padding(.top, 4)

            DirectoryRowCard(
                title: L10n.tr("settings.files.screenshots"),
                url: settings.screenshotDirectoryURL,
                onChoose: { chooseDirectory(current: settings.screenshotDirectoryURL) { settings.screenshotDirectoryURL = $0 } },
                onReveal: { revealDirectory(settings.screenshotDirectoryURL) }
            )

            DirectoryRowCard(
                title: L10n.tr("settings.files.recordings"),
                url: settings.recordingDirectoryURL,
                onChoose: { chooseDirectory(current: settings.recordingDirectoryURL) { settings.recordingDirectoryURL = $0 } },
                onReveal: { revealDirectory(settings.recordingDirectoryURL) }
            )
        }
    }

    // MARK: - Tab 3: Permissions & Startup

    private var permissionsAndStartupTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.tr("settings.permissions.heading"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DarkroomTheme.textPrimary)

            DarkroomCard(padding: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.tr("settings.permissions.launchAtLogin"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DarkroomTheme.textPrimary)
                        Text(launchManager.statusDescription)
                            .font(.system(size: 11.5))
                            .foregroundStyle(DarkroomTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { launchManager.isEnabled },
                        set: { _ = launchManager.setEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(DarkroomTheme.accentAmber)
                }
            }

            DarkroomCard(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L10n.tr("settings.permissions.statusHeading"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(DarkroomTheme.textPrimary)
                        Spacer()
                        DarkroomSecondaryButton(L10n.tr("settings.permissions.openGuide"), systemImage: "shield.checkered", tint: DarkroomTheme.accentAmber, action: onOpenOnboarding)
                    }

                    HairlineDivider(.horizontal)

                    ForEach(PermissionKind.allCases) { kind in
                        HStack {
                            Text(kind.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(DarkroomTheme.textPrimary)
                            Text("(\(kind.requirementBadge))")
                                .font(.system(size: 11))
                                .foregroundStyle(DarkroomTheme.textMuted)
                            Spacer()
                            if permissionManager.isGranted(kind) {
                                Text(L10n.tr("settings.permissions.allowed"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(DarkroomTheme.semanticConfirm)
                            } else {
                                Button(L10n.tr("settings.permissions.locate")) {
                                    permissionManager.requestAndFocus(kind)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(DarkroomTheme.accentAmber)
                            }
                        }
                    }
                }
            }
        }
    }

    private func chooseDirectory(current: URL, onSelect: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = current
        if panel.runModal() == .OK, let url = panel.url {
            onSelect(url)
        }
    }

    private func revealDirectory(_ url: URL) {
        try? FileSaveService.ensureDirectoryExists(url)
        NSWorkspace.shared.open(url)
    }
}

private struct DirectoryRowCard: View {
    let title: String
    let url: URL
    let onChoose: () -> Void
    let onReveal: () -> Void

    var body: some View {
        DarkroomCard(padding: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DarkroomTheme.textPrimary)
                    Text(url.path)
                        .font(DarkroomTheme.monoFont(size: 11, weight: .regular))
                        .foregroundStyle(DarkroomTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                DarkroomSecondaryButton(L10n.tr("settings.dir.open"), action: onReveal)
                DarkroomSecondaryButton(L10n.tr("settings.dir.change"), action: onChoose)
            }
        }
    }
}

private struct ShortcutRecorderControl: View {
    let combo: KeyCombo
    let isRecording: Bool
    let onBeginRecording: () -> Void
    let onFinishCombo: (KeyCombo?) -> Void

    var body: some View {
        Button {
            if !isRecording {
                onBeginRecording()
            } else {
                onFinishCombo(nil)
            }
        } label: {
            Text(isRecording ? L10n.tr("settings.hotkey.prompt") : combo.displayString)
                .font(DarkroomTheme.monoFont(size: 12, weight: .semibold))
                .foregroundStyle(isRecording ? DarkroomTheme.accentAmber : DarkroomTheme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(minWidth: 108)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isRecording ? DarkroomTheme.accentAmberSoft : DarkroomTheme.surfaceRaised)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(isRecording ? DarkroomTheme.accentAmber : DarkroomTheme.borderHairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .background(
            ShortcutKeyCaptureHelper(isActive: isRecording, onCaptured: onFinishCombo)
        )
    }
}

private struct ShortcutKeyCaptureHelper: NSViewRepresentable {
    let isActive: Bool
    let onCaptured: (KeyCombo?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.setActive(isActive, onCaptured: onCaptured)
    }

    @MainActor
    final class Coordinator {
        private var monitor: Any?

        func setActive(_ active: Bool, onCaptured: @escaping (KeyCombo?) -> Void) {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard active else { return }

            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == UInt16(kVK_Escape) && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                    onCaptured(nil)
                    return nil
                }

                let keyCode = UInt32(event.keyCode)
                let mods = KeyModifiers(nsFlags: event.modifierFlags)
                let candidate = KeyCombo(keyCode: keyCode, modifiers: mods)
                if candidate.isValidShortcut {
                    onCaptured(candidate)
                    return nil
                }
                return nil
            }
        }
    }
}
