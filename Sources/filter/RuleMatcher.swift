import Foundation

/// Something that can turn a piece of text into a fixed-length embedding
/// vector. The real implementation (`NLEmbedder`, Mac-only) wraps Apple's
/// on-device `NLEmbedding`; the off-Mac tests inject a deterministic fake. The
/// matcher only ever sees this protocol, which is what keeps all the decision
/// logic platform-independent and unit-testable.
protocol Embedder {
    /// A vector for `text`, or `nil` if the model can't embed it (out of
    /// vocabulary, empty, model unavailable). Vectors from the same embedder
    /// share a dimension; the matcher compares them with cosine similarity.
    func vector(for text: String) -> [Double]?
}

/// The pure heart of filter: given one incoming notification and the user's
/// plain-text rules, decide whether it's important enough to re-raise — and if
/// so, which rule won and why. No Notification-Center, no UserNotifications, no
/// UI: data in, a `MatchResult` out.
///
/// Two signals, deliberately cheap-first:
///
///  1. **Keyword pre-pass.** Salient terms from the rule (proper nouns, topic
///     words) matched literally against the notification text. A proper-noun
///     hit ("Ford", "Azure") is a near-certain match and skips the model
///     entirely — fast, and exactly right for the named-entity rules people
///     actually write.
///  2. **On-device semantic match.** Cosine similarity between the rule's
///     embedding and the notification's. Catches the paraphrases a literal
///     pass misses ("the database is down" vs. a rule about "Postgres
///     problems") without anything leaving the Mac.
///
/// A notification matches a rule when *either* signal clears its threshold; the
/// score is the stronger of the two, and across rules the highest score wins.
/// The matcher never summarizes or rewrites — it returns a yes/no plus the
/// reason.
enum RuleMatcher {

    /// A literal hit on a salient term scores at least this much. Set above
    /// `semanticThreshold` so a confident keyword match always wins the day.
    static let keywordFloor = 0.75

    /// Cosine similarity at or above this counts as a semantic match. Tuned to
    /// admit clear paraphrases while rejecting loosely-related noise; exposed
    /// so the app can let advanced users nudge sensitivity later.
    static let semanticThreshold = 0.45

    /// Classify one notification against all rules. `embedder` is optional: with
    /// none (or one that can't embed), filter degrades gracefully to the
    /// keyword pre-pass alone — still useful for the named-entity rules, and
    /// the exact path the off-Mac tests exercise.
    static func classify(
        _ note: IncomingNotification,
        rules: [FilterRule],
        embedder: Embedder? = nil,
        semanticThreshold: Double = RuleMatcher.semanticThreshold
    ) -> MatchResult {
        let noteText = note.matchText
        let noteTokens = TextNormalize.tokenSet(noteText)
        let noteNormalized = TextNormalize.normalized(noteText)

        // Embed the notification once and reuse it across rules.
        let noteVector = embedder?.vector(for: noteText)

        var best = MatchResult.noMatch

        for rule in rules where rule.enabled {
            let trimmed = rule.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // 1. Keyword pre-pass.
            let (kwScore, terms) = keywordScore(
                rule: trimmed, noteTokens: noteTokens, noteNormalized: noteNormalized
            )

            // 2. Semantic, only if we have vectors on both sides.
            var semScore = 0.0
            if let noteVector, let ruleVector = embedder?.vector(for: trimmed) {
                semScore = max(0, cosine(noteVector, ruleVector))
            }

            let kwHit = kwScore > 0
            let semHit = semScore >= semanticThreshold

            guard kwHit || semHit else { continue }

            // The winning signal for this rule, and how to label it.
            let score: Double
            let method: MatchMethod
            if kwScore >= semScore {
                score = kwScore
                method = .keyword
            } else {
                score = semScore
                method = .semantic
            }

            if score > best.score {
                best = MatchResult(
                    ruleID: rule.id,
                    ruleText: trimmed,
                    score: score,
                    method: method,
                    matchedTerms: terms
                )
            }
        }

        return best
    }

    /// Score the literal keyword overlap between a rule and a notification, and
    /// return which terms hit. A salient term counts when it appears in the
    /// notification as a whole word (single tokens) or as a substring of the
    /// normalized text (multi-word phrases). The score is the strongest matched
    /// term's weight, lifted to at least `keywordFloor` so any real hit clears
    /// the match bar — a named entity in the body is what people most want
    /// caught. Zero means no salient term matched.
    static func keywordScore(
        rule: String,
        noteTokens: Set<String>,
        noteNormalized: String
    ) -> (score: Double, terms: [String]) {
        var matched: [(term: String, weight: Double)] = []

        for salient in TextNormalize.salientTerms(rule) {
            let term = salient.term
            let hit: Bool
            if term.contains(" ") {
                // Multi-word phrase: match against the normalized blob, padded
                // so the phrase lands on word boundaries.
                hit = (" " + noteNormalized + " ").contains(" " + term + " ")
            } else {
                hit = noteTokens.contains(term)
            }
            if hit { matched.append((term, salient.weight)) }
        }

        guard let top = matched.map(\.weight).max() else { return (0, []) }
        // Strongest term sets the floor; a second corroborating hit nudges it
        // up a little, capped at 1.
        let bonus = matched.count > 1 ? 0.1 : 0.0
        let score = min(1.0, max(keywordFloor, top) + bonus)
        return (score, matched.map(\.term))
    }

    /// Cosine similarity of two equal-length vectors, in [-1, 1]. Returns 0 for
    /// mismatched or zero-magnitude vectors.
    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        guard na > 0, nb > 0 else { return 0 }
        return dot / (na.squareRoot() * nb.squareRoot())
    }
}
