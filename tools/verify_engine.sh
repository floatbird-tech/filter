#!/usr/bin/env bash
#
# Compile-check and unit-test filter's pure rule matcher with a REAL Swift
# compiler — on a machine without Xcode or macOS.
#
# filter as a whole needs a Mac: the Notification Center store reader, the
# NaturalLanguage embedder, UserNotifications, SwiftUI and SMAppService only
# exist in the Apple SDKs. But the matcher — RuleMatcher.swift, TextNormalize.swift
# and the models in Rule.swift — is pure Foundation, with the embedding model
# hidden behind the `Embedder` protocol, so it compiles anywhere Swift does.
# This script assembles a throwaway SwiftPM package from the *real* matcher
# sources and the *real* RuleMatcherTests (which inject a deterministic fake
# embedder), then runs `swift test` against it.
#
# Why this exists alongside tools/rule_matcher_check.py: the Python file
# re-ports the logic and checks behaviour; this checks the actual Swift, so it
# catches type/syntax regressions the port can't. On the floatbird Linux VM it
# runs the official `swift` Docker image; on a Mac (or any host with `swift` on
# PATH) it uses that directly. Either way it's a real compiler.
#
#   ./tools/verify_engine.sh
#
set -euo pipefail

FILTER="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${SWIFT_IMAGE:-swift:6.0}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/Sources/filter" "$WORK/Tests/filterTests"

# The pure-Foundation slice — kept as the single source of truth in filter/.
# The EventKit/NaturalLanguage/UserNotifications/SwiftUI files are deliberately
# left out so it builds off-Mac.
cp "$FILTER/Sources/filter/RuleMatcher.swift"        "$WORK/Sources/filter/"
cp "$FILTER/Sources/filter/TextNormalize.swift"      "$WORK/Sources/filter/"
cp "$FILTER/Sources/filter/Models/Rule.swift"        "$WORK/Sources/filter/"
cp "$FILTER/Tests/filterTests/RuleMatcherTests.swift" "$WORK/Tests/filterTests/"

cat > "$WORK/Package.swift" <<'PKG'
// swift-tools-version: 5.9
import PackageDescription

// Throwaway harness: filter's pure rule matcher + its tests, with the
// EventKit/NaturalLanguage/UserNotifications/SwiftUI files deliberately excluded
// so it builds off-Mac. Mirrors the real package's `filter` module name for
// @testable import.
let package = Package(
    name: "filter",
    targets: [
        .target(name: "filter", path: "Sources/filter"),
        .testTarget(name: "filterTests", dependencies: ["filter"], path: "Tests/filterTests"),
    ]
)
PKG

if command -v swift >/dev/null 2>&1; then
    echo "==> swift test (native) on the pure rule matcher"
    ( cd "$WORK" && swift test )
elif command -v docker >/dev/null 2>&1; then
    echo "==> swift test (via $IMAGE) on the pure rule matcher"
    # Run as the host user (HOME inside /work) so .build is owned by us and the
    # cleanup trap can remove it — otherwise SwiftPM writes it as root.
    docker run --rm -u "$(id -u):$(id -g)" -e HOME=/work \
        -v "$WORK:/work" -w /work "$IMAGE" swift test
else
    echo "error: need either 'swift' or 'docker' on PATH" >&2
    exit 1
fi
