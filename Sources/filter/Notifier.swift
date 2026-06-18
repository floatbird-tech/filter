import Foundation
import UserNotifications

/// Re-raises the notifications that matched a rule as **filter's own** alerts.
///
/// macOS gives no app the power to reach into another app's banner and make it
/// stick, so filter does the only thing that works: when an incoming
/// notification matches a rule, it posts a fresh notification *from filter*. The
/// payoff is the model in the pitch — you set the noisy apps to the temporary
/// "Banners" style so their originals auto-vanish, set **filter** to the
/// persistent "Alerts" style, and then the only notifications that linger in
/// Notification Center are the important ones filter re-raised.
///
/// filter never summarizes or rewrites: the re-raised alert repeats the
/// original's title and body verbatim, prefixed with the source app, and notes
/// which rule caught it.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        // Delegate before any authorization request, like peal.
        center.delegate = self
    }

    enum Permission { case notDetermined, denied, granted }

    struct RequestOutcome { let granted: Bool; let error: String? }

    func permission() async -> Permission {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .authorized, .provisional: return .granted
        default: return .denied
        }
    }

    func requestPermission() async -> RequestOutcome {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            return RequestOutcome(granted: granted, error: nil)
        } catch {
            NSLog("filter: notification authorization failed: %@", String(describing: error))
            return RequestOutcome(granted: false, error: error.localizedDescription)
        }
    }

    /// Present filter's own alerts even when filter is frontmost — needed for
    /// the "send a test" self-check to actually show a banner.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    /// Re-raise one matched notification as filter's own alert. The body repeats
    /// the source verbatim; the subtitle names the rule that caught it so the
    /// highlight is explainable, never a summary.
    func raise(_ note: IncomingNotification, rule: String) {
        let content = UNMutableNotificationContent()
        content.title = note.title.isEmpty ? note.appName : "\(note.appName): \(note.title)"
        if !note.subtitle.isEmpty { content.subtitle = note.subtitle }
        content.body = note.body.isEmpty ? note.oneLine : note.body
        content.sound = .default
        // Group filter's highlights together in Notification Center.
        content.threadIdentifier = "filter.highlights"
        if #available(macOS 12.0, *) {
            // Lift it above ordinary banners without claiming the time-sensitive
            // entitlement (which would complicate notarization) — `.active`
            // shows the alert even while the screen is in use.
            content.interruptionLevel = .active
        }
        // Carry the matched rule so a future "why did this fire?" view can read it.
        content.userInfo = ["filterRule": rule, "sourceBundleID": note.appBundleID]

        // Immediate delivery.
        let request = UNNotificationRequest(
            identifier: "filter.highlight.\(note.id)",
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    /// "Are notifications working?" self-check for the setup UI.
    func fireTestNotification() {
        let content = UNMutableNotificationContent()
        content.title = "filter is working"
        content.body = "Important notifications will be re-raised like this. ✌️"
        content.sound = .default
        content.threadIdentifier = "filter.highlights"
        center.add(UNNotificationRequest(
            identifier: "filter.selftest",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        ))
    }
}
