import SwiftUI

/// The Highlights feed: the notifications filter judged important and re-raised,
/// most recent first. Each row shows the source and the verbatim content — never
/// a summary — plus a small badge for *why* it matched (the literal term, or
/// "by meaning"), so the decision is always explainable.
struct HighlightsView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Highlights").font(.subheadline).bold()
                Spacer()
                if !state.highlights.isEmpty {
                    Button("Clear") { state.clearHighlights() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)

            if state.highlights.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(state.highlights) { h in
                            HighlightRow(highlight: h)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(state.seenCount == 0
                 ? "Watching. Highlights show up here when a notification matches a rule."
                 : "\(state.seenCount) notifications seen, none matched your rules yet.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
    }
}

private struct HighlightRow: View {
    let highlight: Highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(highlight.note.appName)
                    .font(.caption).bold()
                    .foregroundStyle(.tint)
                Spacer()
                Text(highlight.date, style: .time)
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if !highlight.note.title.isEmpty {
                Text(highlight.note.title).font(.callout).bold()
            }
            if !highlight.note.body.isEmpty {
                Text(highlight.note.body).font(.caption).foregroundStyle(.primary)
                    .lineLimit(3)
            }
            HStack(spacing: 4) {
                Image(systemName: highlight.method == .keyword ? "text.magnifyingglass" : "brain")
                Text(reason)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var reason: String {
        switch highlight.method {
        case .keyword:
            let terms = highlight.matchedTerms.prefix(2).joined(separator: ", ")
            return terms.isEmpty ? highlight.ruleText : "matched “\(terms)”"
        case .semantic:
            return "matched by meaning · \(highlight.ruleText)"
        case .none:
            return highlight.ruleText
        }
    }
}
