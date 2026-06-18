import Foundation
import ServiceManagement

/// Wraps "open filter at login" via `SMAppService`. A notification filter is
/// only useful if it's actually running to catch them, so this is surfaced in
/// the setup UI.
@MainActor
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Returns the new enabled state (unchanged on failure).
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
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
            // Registration can fail if the app isn't in /Applications or isn't
            // signed; the UI reflects whatever the real status ends up being.
        }
        return isEnabled
    }
}
