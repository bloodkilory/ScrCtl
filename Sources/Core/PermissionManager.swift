import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
import Observation

public enum PermissionKind: String, CaseIterable, Identifiable, Sendable {
    case screenRecording
    case accessibility
    case inputMonitoring
    case microphone

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screenRecording: return L10n.tr("perm.screenRecording.title")
        case .accessibility: return L10n.tr("perm.accessibility.title")
        case .inputMonitoring: return L10n.tr("perm.inputMonitoring.title")
        case .microphone: return L10n.tr("perm.microphone.title")
        }
    }

    public var requirementBadge: String {
        switch self {
        case .screenRecording: return L10n.tr("perm.badge.required")
        case .accessibility: return L10n.tr("perm.badge.recommended")
        case .inputMonitoring: return L10n.tr("perm.badge.optional")
        case .microphone: return L10n.tr("perm.badge.optional")
        }
    }

    public var description: String {
        switch self {
        case .screenRecording:
            return L10n.tr("perm.screenRecording.desc")
        case .accessibility:
            return L10n.tr("perm.accessibility.desc")
        case .inputMonitoring:
            return L10n.tr("perm.inputMonitoring.desc")
        case .microphone:
            return L10n.tr("perm.microphone.desc")
        }
    }

    public var systemSettingsURL: URL? {
        switch self {
        case .screenRecording:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case .inputMonitoring:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        case .microphone:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        }
    }
}

@MainActor
@Observable
public final class PermissionManager {
    public var screenRecordingGranted: Bool = false
    public var accessibilityGranted: Bool = false
    public var inputMonitoringGranted: Bool = false
    public var microphoneStatus: AVAuthorizationStatus = .notDetermined

    public var isGuidedFlowRunning: Bool = false
    public var guidedCurrentStep: PermissionKind?
    public var screenRecordingNeedsRestartHint: Bool = false

    private var initialScreenRecordingGranted: Bool = false
    private var pollTimer: Timer?
    private var guidedQueue: [PermissionKind] = []

    public init() {
        refresh()
        initialScreenRecordingGranted = screenRecordingGranted
    }

    public func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .screenRecording: return screenRecordingGranted
        case .accessibility: return accessibilityGranted
        case .inputMonitoring: return inputMonitoringGranted
        case .microphone: return microphoneStatus == .authorized
        }
    }

    public var hasEssentialPermissions: Bool {
        screenRecordingGranted
    }

    public var allCorePermissionsGranted: Bool {
        screenRecordingGranted && accessibilityGranted
    }

    public var anyPermissionPending: Bool {
        !screenRecordingGranted || !accessibilityGranted || !inputMonitoringGranted
    }

    public func refresh() {
        let screenNow = CGPreflightScreenCaptureAccess()
        if !initialScreenRecordingGranted && screenNow {
            screenRecordingNeedsRestartHint = true
        }
        screenRecordingGranted = screenNow
        accessibilityGranted = AXIsProcessTrusted()
        inputMonitoringGranted = CGPreflightListenEventAccess()
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    }

    /// Fast-path refresh for capture hotkey triggers (~50ms faster than checking all 4 TCC APIs).
    public func refreshScreenRecordingOnly() {
        let screenNow = CGPreflightScreenCaptureAccess()
        if !initialScreenRecordingGranted && screenNow {
            screenRecordingNeedsRestartHint = true
        }
        screenRecordingGranted = screenNow
    }

    /// Directly focuses the target System Settings Privacy pane without spawning a duplicate OS alert dialog
    /// (for Microphone when `.notDetermined`, uses the single native Allow/Deny sheet).
    public func requestAndFocus(_ kind: PermissionKind) {
        switch kind {
        case .screenRecording, .accessibility, .inputMonitoring:
            openSettingsPane(for: kind)
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                    Task { @MainActor in
                        self?.refresh()
                    }
                }
            } else {
                openSettingsPane(for: .microphone)
            }
        }
        startPolling()
    }

    /// Optional manual helper to register ScrCtl in the TCC list if it has not yet appeared in System Settings.
    public func triggerSystemRegistrationPrompt(_ kind: PermissionKind) {
        switch kind {
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
        case .microphone:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor in
                    self?.refresh()
                }
            }
        }
        startPolling()
    }

    public func openSettingsPane(for kind: PermissionKind) {
        guard let url = kind.systemSettingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    /// Starts the one-click sequential guided permission request across all ungranted permissions.
    public func startSequentialGuidedFlow(includeOptional: Bool = true) {
        refresh()
        var candidates: [PermissionKind] = [.screenRecording, .accessibility]
        if includeOptional {
            candidates.append(contentsOf: [.inputMonitoring, .microphone])
        }
        guidedQueue = candidates.filter { !isGranted($0) }
        guard !guidedQueue.isEmpty else {
            isGuidedFlowRunning = false
            guidedCurrentStep = nil
            return
        }
        isGuidedFlowRunning = true
        advanceGuidedFlowIfReady(forceTriggerFirst: true)
        startPolling()
    }

    public func skipCurrentGuidedStep() {
        guard isGuidedFlowRunning, let current = guidedCurrentStep else { return }
        guidedQueue.removeAll { $0 == current }
        if guidedQueue.isEmpty {
            isGuidedFlowRunning = false
            guidedCurrentStep = nil
        } else {
            let next = guidedQueue[0]
            guidedCurrentStep = next
            requestAndFocus(next)
        }
    }

    public func stopGuidedFlow() {
        isGuidedFlowRunning = false
        guidedCurrentStep = nil
        guidedQueue.removeAll()
    }

    public func startPolling() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.handlePollTick()
            }
        }
    }

    public func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    public func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }

    private func handlePollTick() {
        refresh()
        if isGuidedFlowRunning {
            advanceGuidedFlowIfReady(forceTriggerFirst: false)
        }
    }

    private func advanceGuidedFlowIfReady(forceTriggerFirst: Bool) {
        guidedQueue.removeAll { isGranted($0) }
        if guidedQueue.isEmpty {
            isGuidedFlowRunning = false
            guidedCurrentStep = nil
            return
        }
        let next = guidedQueue[0]
        if forceTriggerFirst || guidedCurrentStep != next {
            guidedCurrentStep = next
            requestAndFocus(next)
        }
    }
}
