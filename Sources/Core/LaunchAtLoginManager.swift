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
            return "已启用开机自启"
        case .requiresApproval:
            return "需要在系统设置「登录项」中允许 ScrCtl"
        case .notRegistered:
            return "未开启"
        case .notFound:
            return "请将应用放入「应用程序」文件夹后启用"
        @unknown default:
            return "未知状态"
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
