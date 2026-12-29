import Foundation
import ServiceManagement

/// Wraps the modern login-item API (macOS 13+). Registers DevCommand itself as a
/// launch-at-login item — no helper bundle required.
enum LoginItem {
    /// The switch always reflects macOS. A request only affects the feedback shown after a change.
    struct State {
        let status: SMAppService.Status?
        var requested: Bool? = nil

        var isEnabled: Bool { status == .enabled }
        var canToggle: Bool { isEnabled || status == .notRegistered }
        var needsApproval: Bool { status == .requiresApproval }

        var message: String? {
            if status == nil { return "Open DevCommand.app to use this setting." }
            if needsApproval { return "Allow DevCommand in Login Items to start it at login." }
            if !canToggle { return "macOS couldn’t find the DevCommand login item." }
            guard let requested, requested != isEnabled else { return nil }
            return requested ? "macOS couldn’t turn this on. Try again."
                             : "macOS couldn’t turn this off. Try again."
        }
    }

    static func current(requested: Bool? = nil) -> State {
        // Don't query the login service for a SwiftPM executable or a preview bundle.
        guard Bundle.main.bundleURL.pathExtension == "app", !SettingsBuild.current.isPreview else {
            return State(status: nil)
        }
        return State(status: SMAppService.mainApp.status, requested: requested)
    }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            NSLog("DevCommand: launch-at-login toggle failed: \(error.localizedDescription)")
        }
    }
}
