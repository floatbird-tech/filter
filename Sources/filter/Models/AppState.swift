import Foundation
import SwiftUI
import Combine

/// One entry in the Highlights feed: a notification that matched a rule and was
/// re-raised. Kept verbatim — filter never summarizes — plus how it matched.
struct Highlight: Identifiable, Equatable {
    let id: String
    let note: IncomingNotification
    let ruleText: String
    let method: MatchMethod
    let matchedTerms: [String]
    let date: Date
}

/// The app's single source of truth and orchestrator. Owns the rules, the
/// permission state, the poll timer that reads the Notification Center store,
/// and the bridge from "incoming notification + rules" to "re-raised highlight".
/// Views observe it; everything side-effecting funnels through `tick()`.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    // Persisted
    @Published var rules: [FilterRule] { didSet { saveRules() } }

    // Live state
    @Published private(set) var highlights: [Highlight] = []
    @Published private(set) var notificationPermission: Notifier.Permission = .notDetermined
    @Published private(set) var notificationError: String?
    /// True when the store exists but can't be read — needs Full Disk Access.
    @Published private(set) var needsFullDiskAccess = false
    /// Whether the on-device semantic model loaded (vs. keyword-only fallback).
    @Published private(set) var semanticAvailable = false
    @Published private(set) var lastTick: Date?
    /// Count of notifications seen since launch, matched or not — a quiet "it's
    /// watching" signal for the UI without storing the non-matches.
    @Published private(set) var seenCount = 0

    private let store = NotificationStore()
    private let notifier = Notifier()
    private let embedder = NLEmbedder()
    private let rulesKey = "filter.rules.v1"

    /// How often we read the store for newly delivered notifications. The store
    /// has no change-notification API, so we poll; a couple of seconds is
    /// imperceptible for a banner and gentle on battery.
    private let pollInterval: TimeInterval = 3
    private var timer: Timer?

    /// Keep the feed bounded — it's a glanceable recent list, not an archive.
    private let maxHighlights = 100

    init() {
        self.rules = Self.loadRules(key: rulesKey)
    }

    var isArmed: Bool {
        notificationPermission == .granted && !needsFullDiskAccess
    }

    var loginItemEnabled: Bool { LoginItem.isEnabled }

    // MARK: - Lifecycle

    func start() {
        guard timer == nil else { return }
        semanticAvailable = embedder.isAvailable
        Task { await bootstrap() }
        let t = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func bootstrap() async {
        notificationPermission = await notifier.permission()
        // First read seeds the watermark (returns nothing) and tells us whether
        // Full Disk Access is in place.
        _ = store.newNotifications()
        needsFullDiskAccess = store.requiresFullDiskAccess
    }

    /// One poll: read newly delivered notifications, classify each against the
    /// rules, re-raise and record the matches.
    func tick() {
        let incoming = store.newNotifications()
        needsFullDiskAccess = store.requiresFullDiskAccess
        lastTick = Date()
        guard !incoming.isEmpty else { return }

        for note in incoming {
            seenCount += 1
            let result = RuleMatcher.classify(note, rules: rules, embedder: embedder)
            guard result.isMatch, let ruleText = result.ruleText else { continue }

            notifier.raise(note, rule: ruleText)
            let highlight = Highlight(
                id: note.id,
                note: note,
                ruleText: ruleText,
                method: result.method,
                matchedTerms: result.matchedTerms,
                date: note.date
            )
            highlights.insert(highlight, at: 0)
        }
        if highlights.count > maxHighlights {
            highlights.removeLast(highlights.count - maxHighlights)
        }
    }

    // MARK: - Permissions

    func grantNotificationPermission() async {
        let outcome = await notifier.requestPermission()
        notificationPermission = await notifier.permission()
        if notificationPermission == .granted {
            notificationError = nil
        } else if let error = outcome.error {
            notificationError = "macOS refused the request (\(error)). Enable filter under System Settings › Notifications, then reopen."
        } else {
            notificationError = "macOS didn't show a prompt. Enable filter under System Settings › Notifications, then reopen."
        }
    }

    func openFullDiskAccessSettings() { FullDiskAccess.openSettingsPane() }
    func openNotificationSettings() { FullDiskAccess.openNotificationSettings() }

    func recheckFullDiskAccess() {
        _ = store.newNotifications()
        needsFullDiskAccess = store.requiresFullDiskAccess
    }

    func setLoginItem(_ enabled: Bool) {
        _ = LoginItem.setEnabled(enabled)
        objectWillChange.send()
    }

    func sendTestNotification() { notifier.fireTestNotification() }

    func clearHighlights() { highlights.removeAll() }

    // MARK: - Rule editing

    func addRule() { rules.append(FilterRule(text: "")) }

    func deleteRule(_ rule: FilterRule) { rules.removeAll { $0.id == rule.id } }

    func updateRule(_ rule: FilterRule) {
        guard let i = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[i] = rule
    }

    func ensureStarterRule() {
        if rules.isEmpty { rules = [FilterRule.starter] }
    }

    // MARK: - Persistence

    private func saveRules() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        UserDefaults.standard.set(data, forKey: rulesKey)
    }

    private static func loadRules(key: String) -> [FilterRule] {
        guard
            let data = UserDefaults.standard.data(forKey: key),
            let decoded = try? JSONDecoder().decode([FilterRule].self, from: data)
        else {
            return [FilterRule.starter]
        }
        return decoded
    }
}
