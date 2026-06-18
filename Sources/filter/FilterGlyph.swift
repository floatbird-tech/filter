import AppKit

/// filter's menu-bar mark — a funnel narrowing a wide stream of notifications
/// to the few that matter, with a single dot falling through. It ships as a
/// template PNG pair, `MenuGlyph.png` / `MenuGlyph@2x.png`, in the bundle's
/// Resources; `NSImage(named:)` picks the @1x/@2x rep by backing scale, and the
/// template flag lets macOS tint it to light and dark menu bars.
///
/// The art is generated off-Mac from `tools/MenuGlyph.svg` (see
/// `tools/make_art.sh`). If the bundled art is missing we fall back to the stock
/// funnel SF Symbol so the status item always has *an* icon.
enum FilterGlyph {
    static let menuBar: NSImage = {
        let image = NSImage(named: "MenuGlyph")
            ?? NSImage(systemSymbolName: "line.3.horizontal.decrease",
                       accessibilityDescription: "filter")
        image?.isTemplate = true
        image?.accessibilityDescription = "filter"
        return image ?? NSImage()
    }()
}
