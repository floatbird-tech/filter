import Foundation
import NaturalLanguage

/// The real, on-device embedder: Apple's `NLEmbedding` sentence model, which
/// ships with macOS and runs entirely on the Mac. Nothing a notification
/// contains ever leaves the machine — that privacy-by-construction is the whole
/// reason filter classifies locally instead of calling a cloud LLM.
///
/// It conforms to the matcher's `Embedder` protocol by handing back the raw
/// vector for a string; `RuleMatcher` does the cosine comparison itself, so all
/// the decision logic stays in the pure, unit-tested core. It's used only from
/// the main actor (via `AppState`), so the immutable model reference never
/// crosses an actor boundary.
final class NLEmbedder: Embedder {
    /// The sentence embedding for English. Built once and reused. `nil` if the
    /// model isn't installed for the current locale — in which case the matcher
    /// silently falls back to its keyword pre-pass, which still catches the
    /// named-entity rules people most often write.
    private let model: NLEmbedding?

    init() {
        self.model = NLEmbedding.sentenceEmbedding(for: .english)
    }

    /// Whether the on-device semantic model loaded. Surfaced in the UI so a
    /// user knows whether they're getting semantic matching or keyword-only.
    var isAvailable: Bool { model != nil }

    func vector(for text: String) -> [Double]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return model?.vector(for: trimmed)
    }
}
