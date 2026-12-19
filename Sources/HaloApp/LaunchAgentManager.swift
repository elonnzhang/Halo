import Foundation
import AppKit
import ServiceManagement

/// Manages the Halo login item so the user can opt into auto-launch on login,
/// via `SMAppService.mainApp`.
@MainActor
enum LaunchAgentManager {
    static func apply(enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            NSLog("Halo: failed to \(enabled ? "register" : "unregister") login item: \(error)")
        }
    }
}
