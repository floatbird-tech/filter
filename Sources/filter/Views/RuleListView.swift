import SwiftUI

/// The rule editor: a list of plain-English rules, each a free-text line you can
/// toggle on or off. The placeholder examples are the two from the original
/// request, so what to type is obvious.
struct RuleListView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Notify me about…").font(.subheadline).bold()
                Spacer()
                Button { state.addRule() } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)

            if state.rules.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(state.rules) { rule in
                            RuleRow(rule: rule)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
            }

            Text("Rules are matched on-device against each notification's app, title and text. A named thing — “Ford”, “Azure” — is caught literally; the rest by meaning.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("No rules yet.").foregroundStyle(.secondary)
            Button("Add your first rule") { state.addRule() }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

/// One editable rule row. Edits are committed back to AppState on change.
private struct RuleRow: View {
    @EnvironmentObject private var state: AppState
    let rule: FilterRule

    @State private var text: String = ""
    @State private var enabled: Bool = true
    private let placeholders = [
        "email from Azure about the Postgres database",
        "mentioned in Slack, or messages about Ford Motor Company",
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: $enabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
                .onChange(of: enabled) { _ in commit() }

            TextField(placeholders.randomElement() ?? "", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .onSubmit { commit() }
                .onChange(of: text) { _ in commit() }

            Button { state.deleteRule(rule) } label: {
                Image(systemName: "trash").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .onAppear { text = rule.text; enabled = rule.enabled }
    }

    private func commit() {
        var updated = rule
        updated.text = text
        updated.enabled = enabled
        state.updateRule(updated)
    }
}
