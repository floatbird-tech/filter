#!/usr/bin/env python3
"""Rasterize filter's app art from its SVG sources — off-Mac.

filter as a whole needs a Mac, but its icon and menu-bar glyph are just pixels:
this rasterizes the SVG sources with cairosvg and writes the bundle artifacts
with Pillow, so they're reproducible in git and `make app` copies them in
unchanged. Run via tools/make_art.sh (which supplies cairosvg/Pillow inside a
throwaway container, same pattern as tools/verify_engine.sh) — don't run this
directly unless those libs are already on PATH.

Outputs (committed at the filter/ root):
  AppIcon.icns      — the app icon, every size macOS draws (16→512 @1x/@2x),
                      derived from a 1024px master so each rung is downscaled.
  MenuGlyph.png     — the menu-bar template glyph, 18pt @1x.
  MenuGlyph@2x.png  — the same at 36px for retina menu bars.

The glyph is a *template* image: macOS tints it to the menu bar and uses only
its alpha channel, so the half-alpha incoming dots survive as lighter pixels.
NSImage(named:) picks the @1x/@2x pair by backing scale automatically.
"""
import io
import os

import cairosvg
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
FILTER = os.path.dirname(HERE)


def raster(svg_name, px):
    """Rasterize a tools/ SVG to an RGBA Pillow image at px square."""
    src = os.path.join(HERE, svg_name)
    png = cairosvg.svg2png(url=src, output_width=px, output_height=px)
    return Image.open(io.BytesIO(png)).convert("RGBA")


# App icon: one 1024 master, packed into a multi-resolution .icns.
icns = os.path.join(FILTER, "AppIcon.icns")
raster("AppIcon.svg", 1024).save(icns, format="ICNS")
print(f"wrote {icns} from 1024px master")

# Menu-bar glyph: @1x and @2x template PNGs.
for suffix, px in (("", 18), ("@2x", 36)):
    out = os.path.join(FILTER, f"MenuGlyph{suffix}.png")
    raster("MenuGlyph.svg", px).save(out, format="PNG")
    print(f"wrote {out} ({px}px)")
