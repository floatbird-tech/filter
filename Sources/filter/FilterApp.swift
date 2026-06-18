import SwiftUI
import AppKit

/// filter — a menu-bar agent that reads your incoming notifications, matches
/// them against plain-text rules on-device, and re-raises only the important
/// ones as its own sticky alerts.
///
/// Like peal, the menu-bar item is an explicit `NSStatusItem` owned by the app
/// delegate, not a SwiftUI `MenuBarExtra` — the latter is unreliable from a
/// SwiftPM executable (the status item often never appears). The delegate
/// creates the status item first, before any store/notification work, so the
/// icon is guaranteed to show.
@main
struct FilterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 1. Menu-bar icon FIRST.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = FilterGlyph.menuBar
            button.action = #selector(togglePopover(_:))
            button.target = self
        }
        statusItem = item

        // 2. Host the SwiftUI UI in a transient popover.
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 380, height: 520)
        popover.contentViewController = NSHostingController(
            rootView: MenuView().environmentObject(AppState.shared)
        )

        // 3. Start watching the notification stream.
        AppState.shared.ensureStarterRule()
        AppState.shared.start()
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}
