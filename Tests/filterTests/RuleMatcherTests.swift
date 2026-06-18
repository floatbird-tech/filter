import XCTest
@testable import filter

/// A deterministic, Apple-free stand-in for `NLEmbedder` so the semantic path
/// is testable off-Mac. It collapses words to a small set of "concepts" via an
/// alias table, then represents a text as a concept-count vector — so two
/// phrasings that share *meaning* but no literal words (e.g. "database
/// problems" vs. "Postgres is down") still land close under cosine, which is
/// exactly the behaviour the real on-device embedding provides. Words with no
/// concept fall back to themselves, so unrelated text stays far apart.
struct FakeEmbedder: Embedder {
    static let alias: [String: String] = [
        "azure": "cloud", "aws": "cloud", "cloud": "cloud",
        "postgres": "db", "postgresql": "db", "database": "db", "db": "db",
        "down": "outage", "outage": "outage", "unavailable": "outage",
        "broken": "outage", "failing": "outage", "problem": "outage",
        "problems": "outage", "issue": "outage", "issues": "outage",
        "slack": "slack", "mention": "mention", "mentioned": "mention",
        "reply": "mention", "replied": "mention",
        "invoice": "billing", "payment": "billing", "billing": "billing",
        "ford": "ford", "motor": "ford",
    ]

    // A stable concept ordering so every vector shares a dimension.
    static let concepts: [String] = Array(Set(alias.values)).sorted()

    func vector(for text: String) -> [Double]? {
        let tokens = TextNormalize.tokens(text)
        guard !tokens.isEmpty else { return nil }
        var v = [Double](repeating: 0, count: Self.concepts.count)
        var any = false
        for t in tokens {
            guard let concept = Self.alias[t],
                  let idx = Self.concepts.firstIndex(of: concept) else { continue }
            v[idx] += 1
            any = true
        }
        return any ? v : nil
    }
}

final class RuleMatcherTests: XCTestCase {

    private func note(
        app: String = "Mail",
        title: String = "",
        subtitle: String = "",
        body: String = ""
    ) -> IncomingNotification {
        IncomingNotification(
            id: "n1", appName: app, title: title, subtitle: subtitle,
            body: body, date: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    // MARK: - Keyword pre-pass

    func testProperNounPhraseMatchesLiterally() {
        let rule = FilterRule(text: "messages about Ford Motor Company")
        let n = note(app: "Slack", title: "#general",
                     body: "New filing from Ford Motor Company today")
        let r = RuleMatcher.classify(n, rules: [rule])
        XCTAssertTrue(r.isMatch)
        XCTAssertEqual(r.method, .keyword)
        XCTAssertTrue(r.matchedTerms.contains("ford motor company"))
        XCTAssertGreaterThanOrEqual(r.score, RuleMatcher.keywordFloor)
    }

    func testKeywordWorksWithNoEmbedder() {
        // Degrade gracefully: with no model at all, named-entity rules still fire.
        let rule = FilterRule(text: "anything from Azure about the postgres database")
        let n = note(app: "Azure", title: "Alert", body: "Postgres flexible server restarted")
        let r = RuleMatcher.classify(n, rules: [rule], embedder: nil)
        XCTAssertTrue(r.isMatch)
        XCTAssertEqual(r.method, .keyword)
    }

    func testScaffoldingIsStrippedFromKeywords() {
        // "notify me if I get an email" must not turn "email"/"get" into match terms.
        let terms = TextNormalize.salientTerms("notify me if I get an email about Ford")
        let words = terms.map(\.term)
        XCTAssertEqual(words, ["ford"])
    }

    func testNoMatchOnUnrelatedNotification() {
        let rule = FilterRule(text: "messages about Ford Motor Company")
        let n = note(app: "Calendar", title: "Lunch", body: "Reminder: lunch with Sam")
        let r = RuleMatcher.classify(n, rules: [rule], embedder: FakeEmbedder())
        XCTAssertFalse(r.isMatch)
        XCTAssertEqual(r.method, .none)
    }

    func testDisabledRuleIsIgnored() {
        let rule = FilterRule(text: "messages about Ford Motor Company", enabled: false)
        let n = note(body: "Ford Motor Company quarterly results")
        let r = RuleMatcher.classify(n, rules: [rule])
        XCTAssertFalse(r.isMatch)
    }

    func testEmptyRuleIsSkipped() {
        let r = RuleMatcher.classify(note(body: "anything"),
                                     rules: [FilterRule(text: "   ")])
        XCTAssertFalse(r.isMatch)
    }

    // MARK: - Semantic path

    func testSemanticCatchesParaphraseWithNoSharedWords() {
        // Rule and notification share no salient word, only meaning.
        let rule = FilterRule(text: "production database problems")
        let n = note(app: "PagerDuty", title: "Incident",
                     body: "Postgres cluster is unavailable")
        let r = RuleMatcher.classify(n, rules: [rule], embedder: FakeEmbedder())
        XCTAssertTrue(r.isMatch)
        XCTAssertEqual(r.method, .semantic)
        XCTAssertGreaterThanOrEqual(r.score, RuleMatcher.semanticThreshold)
    }

    func testSemanticRejectsUnrelatedMeaning() {
        let rule = FilterRule(text: "production database problems")
        let n = note(app: "Photos", title: "Memories",
                     body: "Your trip to the coast last summer")
        let r = RuleMatcher.classify(n, rules: [rule], embedder: FakeEmbedder())
        XCTAssertFalse(r.isMatch)
    }

    // MARK: - Across rules

    func testHighestScoringRuleWins() {
        let weakSemantic = FilterRule(text: "database problems")
        let strongKeyword = FilterRule(text: "anything mentioning Ford")
        let n = note(app: "News", title: "Markets",
                     body: "Ford shares climb after the database upgrade")
        let r = RuleMatcher.classify(n, rules: [weakSemantic, strongKeyword],
                                     embedder: FakeEmbedder())
        XCTAssertTrue(r.isMatch)
        XCTAssertEqual(r.method, .keyword)
        XCTAssertEqual(r.ruleText, "anything mentioning Ford")
    }

    // MARK: - Cosine

    func testCosine() {
        XCTAssertEqual(RuleMatcher.cosine([1, 0], [1, 0]), 1, accuracy: 1e-9)
        XCTAssertEqual(RuleMatcher.cosine([1, 0], [0, 1]), 0, accuracy: 1e-9)
        XCTAssertEqual(RuleMatcher.cosine([1, 1], [1, 1]), 1, accuracy: 1e-9)
        XCTAssertEqual(RuleMatcher.cosine([], []), 0, accuracy: 1e-9)
        XCTAssertEqual(RuleMatcher.cosine([1, 2], [1, 2, 3]), 0, accuracy: 1e-9)
    }
}
