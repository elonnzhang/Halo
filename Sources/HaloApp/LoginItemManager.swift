import Foundation
import HaloCore
import ServiceManagement

/// System-reported state of Halo's `SMAppService.mainApp` login item.
enum LoginItemState: Equatable {
    case enabled
    case requiresApproval
    case disabled
}

/// Outcome of requesting a login-item registration or removal.
enum LoginItemApplyOutcome: Equatable {
    case applied(enabled: Bool)
    case requiresApproval
    case failed(String)
}

/// Manages the Halo login item so the user can opt into auto-launch on login,
/// via `SMAppService.mainApp`.
@MainActor
enum LoginItemManager {
    static func currentState() -> LoginItemState {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            return .disabled
        @unknown default:
            return .disabled
        }
    }

    @discardableResult
    static func apply(enabled: Bool) -> LoginItemApplyOutcome {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if currentState() == .enabled {
                    return .applied(enabled: true)
                }
                try service.register()
                switch currentState() {
                case .enabled:
                    return .applied(enabled: true)
                case .requiresApproval:
                    return .requiresApproval
                case .disabled:
                    HaloLog.settings.error("Login item remained disabled after register()")
                    return .failed("Login item remained disabled after registration.")
                }
            } else {
                if currentState() == .disabled {
                    return .applied(enabled: false)
                }
                try service.unregister()
                if currentState() == .disabled {
                    return .applied(enabled: false)
                }
                HaloLog.settings.error("Login item remained active after unregister()")
                return .failed("Login item remained active after unregistration.")
            }
        } catch {
            let state = currentState()
            if enabled {
                if state == .requiresApproval {
                    return .requiresApproval
                }
                if state == .enabled {
                    return .applied(enabled: true)
                }
            } else if state == .disabled {
                return .applied(enabled: false)
            }
            let nsError = error as NSError
            HaloLog.settings.error("Failed to \(enabled ? "register" : "unregister") login item (domain=\(nsError.domain) code=\(nsError.code))")
            return .failed(error.localizedDescription)
        }
    }

    static func openSystemLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
