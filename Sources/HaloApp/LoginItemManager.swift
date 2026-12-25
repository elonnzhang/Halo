import Foundation
import HaloCore
import ServiceManagement

/// Manages the Halo login item so the user can opt into auto-launch on login,
/// via `SMAppService.mainApp`.
@MainActor
enum LoginItemManager {
    static func apply(enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            let nsError = error as NSError
            HaloLog.settings.error("Failed to \(enabled ? "register" : "unregister") login item (domain=\(nsError.domain) code=\(nsError.code))")
        }
    }
}
