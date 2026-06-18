import Foundation
import AppKit

/// Helpers for the one scary permission filter needs: Full Disk Access, which
/// gates the Notification Center store. Reading whether it's granted is done by
/// `NotificationStore` (it just tries to open the store); this type owns the
/// "send the user to the right System Settings pane" side.
enum FullDiskAccess {
    /// Open System Settings straight to Privacy & Security → Full Disk Access,
    /// so the setup wizard can hand the user to the exact toggle rather than
    /// making them dig for it.
    static func openSettingsPane() {
        let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
        NSWorkspace.shared.open(url)
    }

    /// Open System Settings → Notifications, where the user sets filter to the
    /// persistent "Alerts" style and the noisy apps to temporary "Banners".
    static func openNotificationSettings() {
        let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.notifications")!
        NSWorkspace.shared.open(url)
    }
}
