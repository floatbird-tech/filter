import SwiftUI

/// The popover hung off the menu-bar item. A compact header (status + the
/// privacy line), then the setup checklist while permissions are missing, then
/// the two working surfaces: the rule list and the Highlights feed.
struct MenuView: View {
    @EnvironmentObject private var state: AppState
    @State private var tab: Tab = .rules

    enum Tab: String, CaseIterable { case rules = "Rules", highlights = "Highlights" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            if !state.isArmed {
                SetupView()
            } else {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(10)

                switch tab {
                case .rules:      RuleListView()
                case .highlights: HighlightsView()
                }
            }

            Divider()
            footer
        }
        .frame(width: 380, height: 520)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text("filter").font(.headline)
                Text(statusLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var statusLine: String {
        if !state.isArmed { return "Finish setup to start watching" }
        let engine = state.semanticAvailable ? "on-device semantic" : "keyword-only"
        return "Watching · \(engine) · \(state.seenCount) seen"
    }

    private var footer: some View {
        HStack {
            Toggle("Open at login", isOn: Binding(
                get: { state.loginItemEnabled },
                set: { state.setLoginItem($0) }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)

            Spacer()

            Button("Quit") { NSApp.terminate(nil) }
                .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
