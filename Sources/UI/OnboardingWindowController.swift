import AppKit
import SwiftUI

@MainActor
public final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let permissionManager: PermissionManager
    private let launchManager: LaunchAtLoginManager
    private let onComplete: () -> Void

    public init(
        permissionManager: PermissionManager,
        launchManager: LaunchAtLoginManager,
        onComplete: @escaping () -> Void
    ) {
        self.permissionManager = permissionManager
        self.launchManager = launchManager
        self.onComplete = onComplete
        super.init()
    }

    public func present() {
        permissionManager.refresh()
        permissionManager.startPolling()

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let contentView = OnboardingView(
            permissionManager: permissionManager,
            launchManager: launchManager,
            onDone: { [weak self] in
                self?.dismiss()
                self?.onComplete()
            }
        )

        let hostingController = NSHostingController(rootView: contentView)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 590),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.tr("onboarding.windowTitle")
        win.titlebarAppearsTransparent = true
        win.backgroundColor = DarkroomTheme.nsBgCanvas
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentViewController = hostingController
        win.setContentSize(NSSize(width: 600, height: 590))
        win.center()

        window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    public func dismiss() {
        permissionManager.stopGuidedFlow()
        permissionManager.stopPolling()
        window?.orderOut(nil)
        window?.close()
        window = nil
    }

    public func windowWillClose(_ notification: Notification) {
        permissionManager.stopGuidedFlow()
        permissionManager.stopPolling()
        window = nil
    }
}

private struct OnboardingView: View {
    @Bindable var permissionManager: PermissionManager
    let launchManager: LaunchAtLoginManager
    let onDone: () -> Void

    @State private var launchAtLogin: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack(spacing: 12) {
                ViewfinderLogoMark(size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.tr("onboarding.welcomeTitle"))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(DarkroomTheme.textPrimary)
                    Text(L10n.tr("onboarding.welcomeSubtitle"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(DarkroomTheme.textSecondary)
                }
                Spacer()
            }
            .padding(.top, 8)

            // Guided Flow Banner
            if permissionManager.isGuidedFlowRunning, let current = permissionManager.guidedCurrentStep {
                DarkroomCard(padding: 10) {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(DarkroomTheme.accentAmber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tr("onboarding.guidedTitle", current.title))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DarkroomTheme.accentAmber)
                            Text(L10n.tr("onboarding.guidedDesc"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(DarkroomTheme.textSecondary)
                        }
                        Spacer()
                        DarkroomSecondaryButton(L10n.tr("onboarding.skipStep")) {
                            permissionManager.skipCurrentGuidedStep()
                        }
                    }
                }
            }

            // Permission List
            VStack(spacing: 8) {
                ForEach(PermissionKind.allCases) { kind in
                    PermissionRowView(
                        kind: kind,
                        isGranted: permissionManager.isGranted(kind),
                        isCurrentGuided: permissionManager.guidedCurrentStep == kind,
                        onAuthorize: {
                            permissionManager.requestAndFocus(kind)
                        }
                    )
                }
            }

            if permissionManager.anyPermissionPending {
                Text(L10n.tr("onboarding.relaunchHint"))
                    .font(.system(size: 11))
                    .foregroundStyle(DarkroomTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Launch at login toggle
            DarkroomCard(padding: 11) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("onboarding.launchAtLogin"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DarkroomTheme.textPrimary)
                        Text(launchManager.statusDescription)
                            .font(.system(size: 11.5))
                            .foregroundStyle(DarkroomTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("", isOn: $launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(DarkroomTheme.accentAmber)
                        .onChange(of: launchAtLogin) { _, newValue in
                            _ = launchManager.setEnabled(newValue)
                        }
                }
            }

            HairlineDivider(.horizontal)

            // Footer CTAs
            HStack(spacing: 10) {
                if !permissionManager.allCorePermissionsGranted {
                    DarkroomPrimaryButton(
                        permissionManager.isGuidedFlowRunning ? L10n.tr("onboarding.refocusPermission") : L10n.tr("onboarding.startGuided"),
                        systemImage: "arrow.up.right.square"
                    ) {
                        permissionManager.startSequentialGuidedFlow(includeOptional: true)
                    }
                }

                if permissionManager.anyPermissionPending {
                    DarkroomSecondaryButton(L10n.tr("onboarding.relaunchRefresh"), systemImage: "arrow.clockwise") {
                        permissionManager.relaunchApp()
                    }
                } else {
                    Button(L10n.tr("onboarding.refreshStatus")) {
                        permissionManager.refresh()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DarkroomTheme.textSecondary)
                    .padding(.horizontal, 8)
                }

                Spacer()

                if permissionManager.hasEssentialPermissions {
                    DarkroomPrimaryButton(L10n.tr("onboarding.getStarted"), systemImage: "checkmark", accent: DarkroomTheme.semanticConfirm, action: onDone)
                } else {
                    DarkroomSecondaryButton(L10n.tr("onboarding.later"), action: onDone)
                }
            }
        }
        .padding(20)
        .frame(width: 600)
        .background(DarkroomTheme.bgCanvas)
        .onAppear {
            launchAtLogin = launchManager.isEnabled
        }
    }
}

private struct PermissionRowView: View {
    let kind: PermissionKind
    let isGranted: Bool
    let isCurrentGuided: Bool
    let onAuthorize: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isGranted ? DarkroomTheme.semanticConfirmSoft : DarkroomTheme.surfaceRaised)
                    .frame(width: 30, height: 30)
                Image(systemName: isGranted ? "checkmark" : "lock.shield")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isGranted ? DarkroomTheme.semanticConfirm : DarkroomTheme.accentAmber)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(kind.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DarkroomTheme.textPrimary)

                    Text(kind.requirementBadge)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(kind == .screenRecording ? DarkroomTheme.accentAmber : DarkroomTheme.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(kind == .screenRecording ? DarkroomTheme.accentAmberSoft : DarkroomTheme.surfaceRaised)
                        )
                }
                Text(kind.description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DarkroomTheme.textSecondary)
                    .lineLimit(2)
            }

            Spacer()

            if isGranted {
                Text(L10n.tr("onboarding.granted"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DarkroomTheme.semanticConfirm)
                    .padding(.horizontal, 8)
            } else {
                DarkroomSecondaryButton(L10n.tr("onboarding.authorize"), systemImage: "arrow.up.forward.app", tint: DarkroomTheme.accentAmber, action: onAuthorize)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .fill(DarkroomTheme.surfacePanel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DarkroomTheme.panelRadius, style: .continuous)
                .strokeBorder(isCurrentGuided ? DarkroomTheme.accentAmber : DarkroomTheme.borderHairline, lineWidth: isCurrentGuided ? 1.5 : 1)
        )
    }
}
