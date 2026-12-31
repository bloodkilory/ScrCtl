import Foundation
import ServiceManagement

@MainActor
public final class LaunchAtLoginManager {
    public init() {}

    public var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    public var isEnabled: Bool {
        status == .enabled
    }

    public var statusDescription: String {
        switch status {
        case .enabled:
            return L10n.tr("login.enabled")
        case .requiresApproval:
            return L10n.tr("login.requiresApproval")
        case .notRegistered:
            return L10n.tr("login.notRegistered")
        case .notFound:
            return L10n.tr("login.notFound")
        @unknown default:
            return L10n.tr("login.unknown")
        }
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Result<Bool, Error> {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return .success(isEnabled)
        } catch {
            return .failure(error)
        }
    }
}
