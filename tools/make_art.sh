#!/usr/bin/env bash
#
# Regenerate filter's app art (AppIcon.icns + the MenuGlyph template PNGs) from
# the SVG sources in tools/ — off-Mac.
#
# filter's icon and menu-bar glyph are checked into git as reproducible
# artifacts: `make app` copies them into the bundle unchanged, so the art never
# depends on a Mac being present at build time. This script regenerates those
# artifacts from the SVG sources whenever the art changes.
#
# It needs cairosvg (to rasterize the SVGs) and Pillow (to pack the .icns / write
# the PNGs). Those aren't on the floatbird Linux VM, so — exactly like
# tools/verify_engine.sh — it runs the work inside a throwaway container. apt
# installs libcairo2 and pip pulls cairosvg/Pillow; the container runs as root
# (apt needs it) and chowns the output back to the host user before exiting so
# the artifacts are yours, not root's. On a host that already has cairosvg +
# Pillow on PATH, set ART_NATIVE=1 to skip Docker.
#
#   ./tools/make_art.sh
#
set -euo pipefail

FILTER="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${ART_IMAGE:-python:3.12-slim}"

if [ "${ART_NATIVE:-0}" = "1" ]; then
    echo "==> build_art.py (native)"
    python3 "$FILTER/tools/build_art.py"
elif command -v docker >/dev/null 2>&1; then
    echo "==> build_art.py (via $IMAGE)"
    docker run --rm \
        -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
        -v "$FILTER:/work" -w /work "$IMAGE" bash -c '
            set -e
            apt-get update -qq >/dev/null
            apt-get install -y -qq libcairo2 >/dev/null
            pip install --quiet --no-input cairosvg pillow >/dev/null
            python3 tools/build_art.py
            chown "$HOST_UID:$HOST_GID" AppIcon.icns MenuGlyph.png MenuGlyph@2x.png
        '
else
    echo "error: need docker, or set ART_NATIVE=1 with cairosvg+Pillow on PATH" >&2
    exit 1
fi

echo "→ AppIcon.icns, MenuGlyph.png, MenuGlyph@2x.png in $FILTER/"
