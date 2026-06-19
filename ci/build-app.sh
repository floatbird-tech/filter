#!/usr/bin/env bash
#
# build-app.sh — build the unsigned, zipped macOS .app for filter.
#
# filter is a native SwiftPM menu-bar app, so there is no Electron/Node step:
# `make app` compiles the release binary and assembles filter.app (ad-hoc
# signed — enough to launch and show the menu-bar icon; not Gatekeeper-
# notarized, same as aloud-desktop's unsigned build). This script then zips the
# bundle into release/*.zip, the same output convention aloud-desktop's
# ci/build-app.sh uses, so the release mirror (.github/workflows/mirror.yml)
# can attach it uniformly. Run from the filter/ directory on a macOS runner.

set -euo pipefail

# Compile + assemble the ad-hoc-signed bundle (this is the exact target the
# per-push macOS CI already exercises, so the build path is verified).
make app

# Zip the .app preserving its bundle structure. `ditto -c -k --keepParent` is
# the macOS-correct way to archive an .app (same as the Makefile's notarize
# target); a plain `zip` can mangle symlinks/resource forks inside the bundle.
mkdir -p release
rm -f release/*.zip
ditto -c -k --keepParent filter.app release/filter-macos.zip

echo "→ Built release/filter-macos.zip"
