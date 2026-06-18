# filter — build, bundle, sign, notarize.
#
# A menu-bar agent is small enough to ship without an .xcodeproj: SwiftPM builds
# the binary, this Makefile wraps it into a proper .app bundle, and the usual
# codesign / notarytool steps make it Gatekeeper-friendly.
#
#   make app          # build a runnable filter.app (auto-signs with a real cert
#                     # if one is in your keychain, else ad-hoc)
#   make run          # build the app and launch it
#   make test         # run the matcher unit tests (needs Swift/macOS)
#   make verify-engine# compile + test the real Swift rule matcher off-Mac (docker)
#   make test-logic   # behavioural check of the matcher (Python, any OS)
#   make art          # regenerate AppIcon.icns + MenuGlyph PNGs off-Mac (docker)
#   make sign         # codesign with your Developer ID (set SIGN_IDENTITY)
#   make notarize     # submit the zipped app to Apple (set KEYCHAIN_PROFILE)

APP        := filter.app
BIN        := .build/release/filter
CONTENTS   := $(APP)/Contents

SIGN_IDENTITY   ?= -
KEYCHAIN_PROFILE ?= filter-notary

# filter is NOT sandboxed (see filter.entitlements): an ad-hoc-signed `make run`
# can grant Notifications locally, no paid cert needed. A real keychain identity
# is nicer (stable code identity → macOS remembers grants across rebuilds), so
# when no identity is given, prefer a real one if the keychain has it, else
# ad-hoc "-". CI has no real identity and falls back cleanly.
ifeq ($(SIGN_IDENTITY),-)
RESOLVED_IDENTITY := $(shell security find-identity -v -p codesigning 2>/dev/null | grep -m1 -oE '"(Apple Development|Developer ID Application)[^"]*"' | tr -d '"')
endif
RESOLVED_IDENTITY := $(if $(RESOLVED_IDENTITY),$(RESOLVED_IDENTITY),$(SIGN_IDENTITY))

.PHONY: build app run test verify-engine test-logic art sign notarize clean

build:
	swift build -c release

app: build
	rm -rf $(APP)
	mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources
	cp $(BIN) $(CONTENTS)/MacOS/filter
	cp Info.plist $(CONTENTS)/Info.plist
	@if [ -f AppIcon.icns ]; then cp AppIcon.icns $(CONTENTS)/Resources/AppIcon.icns; fi
	# Menu-bar glyph (template PNG @1x/@2x), generated off-Mac by `make art`.
	@for g in MenuGlyph.png MenuGlyph@2x.png; do \
		if [ -f "$$g" ]; then cp "$$g" "$(CONTENTS)/Resources/$$g"; fi; \
	done
	@/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" $(CONTENTS)/Info.plist >/dev/null
	# Sign the bundle (SIGN_IDENTITY defaults to ad-hoc "-"). An *unsigned*
	# bundle linking UserNotifications doesn't launch cleanly and the menu-bar
	# icon never appears. Ad-hoc is enough — filter is not sandboxed.
	codesign --force \
		--entitlements filter.entitlements \
		--sign "$(RESOLVED_IDENTITY)" $(APP)
	@echo "→ Built and signed $(APP) (identity: $(RESOLVED_IDENTITY))"
	@if [ "$(RESOLVED_IDENTITY)" = "-" ]; then \
		echo "ℹ  Ad-hoc signed: Notifications work for local testing. A real cert"; \
		echo "   is optional — it just makes macOS remember grants across rebuilds."; \
	fi

run: app
	open $(APP)

test:
	swift test

# Compile AND unit-test the pure rule matcher with a real Swift compiler on a
# machine without Xcode — uses native `swift` if present, else the official
# `swift` Docker image. Runs on the floatbird Linux VM.
verify-engine:
	./tools/verify_engine.sh

# Behavioural guard for the pure matcher. A faithful port of RuleMatcherTests,
# so it runs on any OS (no Swift, no Apple frameworks).
test-logic:
	python3 tools/rule_matcher_check.py

# Regenerate the app art (AppIcon.icns + MenuGlyph PNGs) from the SVG sources in
# tools/, off-Mac. The outputs are committed, so `make app` doesn't need this —
# run it only when the SVG art changes.
art:
	./tools/make_art.sh

sign: app
	codesign --force --deep --options runtime \
		--entitlements filter.entitlements \
		--sign "$(RESOLVED_IDENTITY)" $(APP)
	@echo "→ Signed with: $(RESOLVED_IDENTITY)"

# Requires a stored notarytool keychain profile, created once with:
#   xcrun notarytool store-credentials filter-notary \
#     --apple-id you@example.com --team-id TEAMID --password <app-specific-pw>
notarize: sign
	ditto -c -k --keepParent $(APP) filter.zip
	xcrun notarytool submit filter.zip --keychain-profile "$(KEYCHAIN_PROFILE)" --wait
	xcrun stapler staple $(APP)
	@echo "→ Notarized and stapled $(APP)"

clean:
	rm -rf .build $(APP) filter.zip
