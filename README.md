# filter

> **Public mirror.** filter — a plain-English VIP filter for your Mac notifications. Write rules the way you'd say them; it matches every notification on-device and re-raises only the important ones as sticky alerts. Nothing leaves your Mac.
>
> This repository is a read-only mirror of a subtree of the private
> [floatbird](https://floatbird.com) monorepo, published automatically on each
> release. The canonical source lives in the private repo, so issues and pull
> requests opened here may not be monitored. Released binaries (where present)
> are attached to this repo's [Releases](../../releases).
>
> Licensed under the MIT License — see [LICENSE](./LICENSE).

---

# filter

A tiny macOS menu-bar app that reads your **incoming notification stream**,
matches each one against **plain-English rules** — on-device, nothing uploaded —
and **re-raises only the important ones** as its own sticky alerts. A VIP filter
for everything that buzzes your Mac.

You write rules the way you'd say them:

> email from **Azure** about the **Postgres** database
> mentioned in **Slack**, or messages about **Ford Motor Company**

filter never summarizes or rewrites a notification. It only ever decides
*whether* one matters, and if it does, raises it again so it doesn't scroll past.

## How it works

macOS gives no app the power to reach into another app's banner and make it
stick. So filter does the only thing that actually works, the model the pitch
settled on:

1. It **reads the Notification Center store** (the OS's log of delivered
   notifications) to see every banner, from every app — no per-source
   integration, no OAuth.
2. For each new one it **classifies on-device**: a fast literal **keyword
   pre-pass** catches named things ("Ford", "Azure"), and Apple's
   **`NaturalLanguage`** sentence embeddings catch the paraphrases a literal
   pass misses ("the database is down" against a rule about "Postgres
   problems"). Nothing leaves the Mac.
3. On a match it **re-raises** the notification as filter's own alert, verbatim,
   with a note of which rule caught it.

You then set filter to the persistent **Alerts** notification style and your
chatty apps to temporary **Banners**, so the only notifications that linger in
Notification Center are the ones filter judged important.

This is **Approach C** from the pitch (issue #209): on-device, no API key, fully
private. If Apple's on-device matching proves too blunt on subtle rules, the
matcher is structured to drop in a cloud classifier (Approach A) without
touching anything else — see "How it's built".

## On-device & private

filter asks for two grants, both standard macOS prompts:

1. **Notifications** — to re-raise the important ones.
2. **Full Disk Access** — the Notification Center store sits under another app
   group's container, which macOS gates behind Full Disk Access. There is no
   narrower way to observe the stream; filter only ever *reads* it.

No network code, no account, no key. Notification contents are matched locally
by Apple's bundled model and are never stored beyond the in-memory Highlights
feed (a bounded recent list you can clear).

## How it's built

Pure SwiftUI + AppKit + UserNotifications + NaturalLanguage + SQLite, no
third-party dependencies. macOS 13+.

```
Sources/filter/
  FilterApp.swift        @main — the NSStatusItem + popover (like peal)
  FilterGlyph.swift      the menu-bar funnel glyph (template, with SF-symbol fallback)
  Models/
    Rule.swift              IncomingNotification, FilterRule, MatchResult (pure)
    AppState.swift          orchestrator: rules + poll + classify + re-raise + feed
  RuleMatcher.swift        the pure heart — notification + rules + embedder → verdict
  TextNormalize.swift      pure tokenizing + salient-term extraction
  NLEmbedder.swift         on-device NaturalLanguage embedding (conforms to Embedder)
  NotificationStore.swift  read-only Notification Center store reader (SQLite)
  Notifier.swift           UNUserNotificationCenter — re-raises matches
  FullDiskAccess.swift     opens the right System Settings panes
  LoginItem.swift          SMAppService "open at login"
  Views/                   MenuView, SetupView, RuleListView, HighlightsView
Tests/filterTests/       matcher unit tests (with a deterministic fake embedder)
```

The matcher (`RuleMatcher.swift`) has **no** Apple-framework dependency — the
embedding model is hidden behind the `Embedder` protocol, so it's plain data in,
verdict out. That's why all the decision logic (the keyword pre-pass, salient
term weighting, the semantic threshold, highest-score-wins) lives there and is
covered by unit tests, and it's also the seam where a cloud classifier
(Approach A) would slot in: implement `Embedder` against an LLM, leave the rest
untouched.

Because that logic is platform-independent, it's verifiable **off-Mac** two ways
— the same discipline as peal:

- **`make verify-engine`** compiles *and* unit-tests the **real Swift** matcher
  on any machine with `swift` or Docker — [`tools/verify_engine.sh`](tools/verify_engine.sh)
  assembles a throwaway package from the actual `RuleMatcher.swift`,
  `TextNormalize.swift`, `Rule.swift` and `RuleMatcherTests.swift` (which injects
  a deterministic fake embedder) and runs `swift test`. The strongest check
  without a Mac: a real compiler, so it catches type/syntax regressions.
- **`make test-logic`** runs [`tools/rule_matcher_check.py`](tools/rule_matcher_check.py),
  a faithful Python port of the matcher and every test case, with no Swift or
  Apple dependency at all — the lowest-common-denominator behavioural guard that
  runs anywhere.

When you change `RuleMatcher.swift`, `TextNormalize.swift` or `Rule.swift`, keep
the Python port in sync. What neither can check is the Mac integration layer —
the Notification Center store reader, the `NaturalLanguage` embedder, the
UserNotifications path, and the SwiftUI UI — that needs a Mac (or the macOS CI
runner below).

## Icon & menu-bar glyph

filter's mark is a **funnel**: a wide stream of incoming notifications (three
dots above the mouth) narrowed to the single one that matters (one dot falling
from the spout) — the twist that says what filter does.

- **App icon** — `AppIcon.icns`, a Big Sur squircle: an aurora-cyan funnel on a
  deep nightfield, matching floatbird.com's palette.
- **Menu-bar glyph** — `MenuGlyph.png` / `MenuGlyph@2x.png`, a *template* image
  (auto-tints to light/dark menu bars), the same funnel with the incoming dots
  at half-alpha and the kept dot full. filter is `LSUIElement` (no Dock icon),
  so the menu bar is its highest-leverage pixel.

Both are checked into git as reproducible artifacts, rendered **off-Mac** from
the SVG sources in [`tools/`](tools/):

```sh
make art     # rasterize tools/AppIcon.svg + tools/MenuGlyph.svg → the artifacts
```

[`tools/make_art.sh`](tools/make_art.sh) runs [`tools/build_art.py`](tools/build_art.py)
inside a throwaway container (cairosvg + Pillow), the same pattern as
`verify-engine`. `make app` just copies the committed outputs into the bundle.

## Build & run

Requires Xcode command-line tools on macOS 13+.

```sh
make app     # build filter.app (ad-hoc signed; notifications work locally)
make run     # build and launch
make test    # run the matcher tests
```

`make app` signs `filter.app`, which is what makes it launch and show its
menu-bar icon — filter links UserNotifications, and an *unsigned* bundle of that
kind doesn't launch cleanly. Ad-hoc signing (the default) is enough; filter is
*not* sandboxed (see `filter.entitlements`), so no paid Developer cert is needed
to test it. For distribution it needs a Developer ID signature and notarization:

```sh
make sign     SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
make notarize KEYCHAIN_PROFILE=filter-notary
```

(One-time notary setup is documented in the `Makefile`.) An un-notarized build
trips Gatekeeper — same caveat as peal/btkey.

## Continuous integration

The full app — its store reader, NaturalLanguage, UserNotifications and SwiftUI
layer — can't be compiled on floatbird's Linux build VM (only the pure matcher
can, via `make verify-engine`), so [`ci/filter.yml`](ci/filter.yml) builds and
tests the whole thing on a macOS runner. Aaron installs it once into
`.github/workflows/filter.yml` (the agent token can't write under
`.github/workflows/`); after that, every push touching `filter/**` compiles
filter in CI and surfaces errors in the PR checks.

## Status

v0.1 — first build. The pure matcher (keyword pre-pass + on-device semantic
match, highest-score-wins) is implemented and **verified off-Mac** two ways
(`make verify-engine` compiles and tests the real Swift on Linux; `make
test-logic` passes the Python behavioural port). The Mac integration layer — the
Notification Center store reader, the `NaturalLanguage` embedder, the
re-raising notifier, the login item, and the full popover UI (setup checklist,
rule editor, Highlights feed) — is implemented and awaits its first compile on
the macOS CI runner, plus the human-only step: running `filter.app` on a Mac,
granting Notifications + Full Disk Access, and confirming real banners get
re-raised. The Notification Center store schema is undocumented and can shift
between macOS releases — `NotificationStore.swift` reads it defensively, and the
on-Mac audit is where any drift would first show.
