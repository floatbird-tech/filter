import SwiftUI

/// The first-run checklist. filter needs two grants — Notifications (to re-raise
/// the important ones) and Full Disk Access (to read the notification stream) —
/// and works best once the noisy apps are set to temporary banners. Each step
/// states plainly what it's for; nothing is asked without a reason.
struct SetupView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Two quick grants and filter starts watching. Everything stays on this Mac — notifications are matched locally and never leave it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                step(
                    done: state.notificationPermission == .granted,
                    title: "Allow notifications",
                    detail: "So filter can re-raise the important ones as sticky alerts."
                ) {
                    Button("Allow…") { Task { await state.grantNotificationPermission() } }
                }

                if let err = state.notificationError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }

                step(
                    done: !state.needsFullDiskAccess,
                    title: "Grant Full Disk Access",
                    detail: "macOS has no API to observe other apps' notifications, so filter reads the notification log directly — which needs Full Disk Access. Add filter, then click Re-check."
                ) {
                    HStack {
                        Button("Open Settings…") { state.openFullDiskAccessSettings() }
                        Button("Re-check") { state.recheckFullDiskAccess() }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Recommended").font(.caption).bold().foregroundStyle(.secondary)
                    Text("Set filter to the **Alerts** style so highlights stay put, and your chatty apps to **Banners** so their originals auto-vanish. Then the only notifications that linger are the ones filter caught.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Open Notification settings…") { state.openNotificationSettings() }
                        .font(.caption)
                }
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private func step<Control: View>(
        done: Bool,
        title: String,
        detail: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.green : Color.secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout).bold()
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if !done { control() }
            }
        }
    }
}
