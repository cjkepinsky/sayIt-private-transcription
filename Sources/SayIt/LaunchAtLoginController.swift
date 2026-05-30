import Foundation
import ServiceManagement

final class LaunchAtLoginController {
    func report() -> LaunchAtLoginReport {
        LaunchAtLoginReport(status: SMAppService.mainApp.status)
    }

    func setEnabled(_ isEnabled: Bool) throws {
        let service = SMAppService.mainApp

        if isEnabled {
            switch service.status {
            case .enabled:
                return
            case .requiresApproval:
                throw LaunchAtLoginError.requiresApproval
            case .notRegistered, .notFound:
                try service.register()
            @unknown default:
                try service.register()
            }
        } else {
            switch service.status {
            case .notRegistered, .notFound:
                return
            case .enabled, .requiresApproval:
                try service.unregister()
            @unknown default:
                try service.unregister()
            }
        }
    }
}

struct LaunchAtLoginReport {
    let status: SMAppService.Status

    var isEnabled: Bool {
        status == .enabled
    }

    var message: String {
        switch status {
        case .enabled:
            return "Launch at login is enabled."
        case .notRegistered:
            return "Launch at login is disabled."
        case .requiresApproval:
            return "Launch at login needs approval in System Settings > General > Login Items."
        case .notFound:
            return "Launch at login is unavailable for this app bundle."
        @unknown default:
            return "Launch at login status is unknown."
        }
    }
}

private enum LaunchAtLoginError: LocalizedError {
    case requiresApproval

    var errorDescription: String? {
        "SayIt is registered but needs approval in System Settings > General > Login Items."
    }
}
