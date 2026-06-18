import Foundation

/// One incoming notification, reduced to just what the matcher needs.
///
/// Deliberately a plain value type with no AppKit / Notification-Center
/// dependency, so the matcher (`RuleMatcher`) compiles and unit-tests on any
/// platform. The macOS layer (`NotificationStore`) maps a decoded record from
/// the Notification Center store into this.
struct IncomingNotification: Equatable, Identifiable {
    let id: String          // stable per-delivery identifier (store rowid)
    let appName: String     // human app name, e.g. "Mail"
    let appBundleID: String // e.g. "com.apple.mail"
    let title: String
    let subtitle: String
    let body: String
    let date: Date

    init(
        id: String,
        appName: String,
        appBundleID: String = "",
        title: String,
        subtitle: String = "",
        body: String,
        date: Date
    ) {
        self.id = id
        self.appName = appName
        self.appBundleID = appBundleID
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.date = date
    }

    /// Everything a rule is matched against, as one normalized blob: the app
    /// name (so "from Slack" can match) plus the title, subtitle and body. The
    /// bundle id is left out — it's machinery, not language.
    var matchText: String {
        [appName, title, subtitle, body]
            .filter { !$0.isEmpty }
            .joined(separator: ". ")
    }

    /// A short label for the highlights feed and the re-raised alert body.
    var oneLine: String {
        let head = title.isEmpty ? appName : title
        let rest = [subtitle, body].filter { !$0.isEmpty }.joined(separator: " — ")
        return rest.isEmpty ? head : "\(head): \(rest)"
    }
}

/// A plain-text "VIP" rule: a sentence describing what's important enough to
/// re-raise as a sticky alert, e.g. "email from Azure about the Postgres
/// database" or "mentioned in Slack, or messages about Ford Motor Company".
///
/// The rule is never rewritten or summarized — the matcher only ever decides
/// *whether* an incoming notification satisfies it. That honesty is the whole
/// point: filter highlights, it doesn't paraphrase.
struct FilterRule: Codable, Identifiable, Equatable {
    var id: UUID
    var text: String
    var enabled: Bool

    init(id: UUID = UUID(), text: String, enabled: Bool = true) {
        self.id = id
        self.text = text
        self.enabled = enabled
    }

    static let starter = FilterRule(
        text: "Mentioned by name, or a reply to something I sent"
    )
}

/// Why a notification matched (or didn't), for the feed and for debugging the
/// thresholds. `.keyword` means a salient term from the rule appeared
/// literally; `.semantic` means the on-device embedding judged the meaning
/// close enough; `.none` means no enabled rule cleared the bar.
enum MatchMethod: String, Equatable {
    case keyword
    case semantic
    case none
}

/// The matcher's verdict for one notification against the whole rule set: the
/// best-matching enabled rule (if any), the score that won, how it matched, and
/// which literal terms (if any) were the reason — so the UI can show *why* an
/// alert was raised without ever summarizing the content.
struct MatchResult: Equatable {
    let ruleID: UUID?
    let ruleText: String?
    let score: Double           // 0…1
    let method: MatchMethod
    let matchedTerms: [String]

    var isMatch: Bool { method != .none }

    static let noMatch = MatchResult(
        ruleID: nil, ruleText: nil, score: 0, method: .none, matchedTerms: []
    )
}
