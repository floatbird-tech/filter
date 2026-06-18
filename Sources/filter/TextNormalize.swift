import Foundation

/// Pure text helpers shared by the matcher: tokenizing, stripping the
/// imperative scaffolding a person wraps a rule in ("notify me if I get …"),
/// and pulling out the *salient* terms — the proper nouns and topic words that
/// actually carry the rule's intent. No Apple frameworks, so it compiles and
/// tests off-Mac.
enum TextNormalize {

    /// Words that describe the *plumbing* of a rule rather than its topic:
    /// imperative scaffolding ("notify me if"), channel words ("email",
    /// "slack message"), and ordinary English stopwords. Stripped before we
    /// decide which words are worth a literal keyword match, so a rule like
    /// "notify me if I get an email about Ford" keys on **Ford**, not on
    /// "notify", "email", or "get".
    static let scaffolding: Set<String> = [
        // imperative scaffolding
        "notify", "tell", "alert", "let", "know", "me", "if", "when", "whenever",
        "get", "got", "receive", "received", "there", "is", "are", "any", "some",
        "i", "my", "a", "an", "the", "to", "of", "for", "about", "regarding",
        "on", "in", "with", "from", "by", "and", "or", "that", "this", "it",
        "anything", "something", "please", "want", "wanna", "would", "like",
        // channel / medium words — they say where, not what
        "email", "emails", "mail", "message", "messages", "msg", "dm", "dms",
        "notification", "notifications", "ping", "pinged", "text", "texts",
        "chat", "thread", "reply", "replies", "comment", "comments", "mention",
        "mentioned", "mentions", "post", "posts", "anyone", "someone",
    ]

    /// Lowercase, fold punctuation to spaces, collapse whitespace.
    static func normalized(_ text: String) -> String {
        let lowered = text.lowercased()
        let folded = lowered.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(folded).split(separator: " ").joined(separator: " ")
    }

    /// All word tokens of length ≥ 2, lowercased.
    static func tokens(_ text: String) -> [String] {
        normalized(text).split(separator: " ").map(String.init).filter { $0.count >= 2 }
    }

    /// The set of word tokens, for fast membership tests.
    static func tokenSet(_ text: String) -> Set<String> {
        Set(tokens(text))
    }

    /// A salient term carries the rule's topic and gets a weight by how
    /// distinctive it is. Proper nouns (capitalized in the original rule, or
    /// part of a capitalized phrase) are the strongest literal signals; an
    /// ordinary lowercase topic word ("postgres", "invoice") is weaker but
    /// still meaningful; scaffolding and stopwords are dropped entirely.
    struct SalientTerm: Equatable {
        let term: String      // lowercased, possibly multi-word ("ford motor company")
        let weight: Double    // 1.0 proper-noun phrase, 0.85 proper noun, 0.6 topic word
    }

    /// Extract the salient terms from a rule's text. Runs over the *original*
    /// (cased) text so capitalization can mark proper nouns, then folds to
    /// lowercase for matching. Adjacent capitalized words are joined into one
    /// phrase term ("Ford Motor Company") so the phrase is matched whole.
    static func salientTerms(_ ruleText: String) -> [SalientTerm] {
        // Split into "words" keeping only letters/digits, but remember casing.
        var words: [String] = []
        var current = ""
        for ch in ruleText {
            if ch.isLetter || ch.isNumber {
                current.append(ch)
            } else {
                if !current.isEmpty { words.append(current); current = "" }
            }
        }
        if !current.isEmpty { words.append(current) }

        var terms: [SalientTerm] = []
        var seen = Set<String>()
        var i = 0
        while i < words.count {
            let word = words[i]
            let lower = word.lowercased()
            let isProper = word.first?.isUppercase == true && word.count >= 2

            // Greedily join a run of capitalized words into one phrase term,
            // but only count the words that aren't scaffolding (so "About Ford
            // Motor Company" → "ford motor company").
            if isProper {
                var phrase = [word]
                var j = i + 1
                while j < words.count,
                      words[j].first?.isUppercase == true,
                      words[j].count >= 2 {
                    phrase.append(words[j]); j += 1
                }
                let kept = phrase.filter { !scaffolding.contains($0.lowercased()) }
                if !kept.isEmpty {
                    let joined = kept.joined(separator: " ").lowercased()
                    let weight = kept.count >= 2 ? 1.0 : 0.85
                    if seen.insert(joined).inserted {
                        terms.append(SalientTerm(term: joined, weight: weight))
                    }
                }
                i = j
                continue
            }

            // A plain lowercase word: keep it only if it's a topic word, not
            // scaffolding, and long enough to be distinctive.
            if lower.count >= 3, !scaffolding.contains(lower) {
                if seen.insert(lower).inserted {
                    terms.append(SalientTerm(term: lower, weight: 0.6))
                }
            }
            i += 1
        }
        return terms
    }
}
