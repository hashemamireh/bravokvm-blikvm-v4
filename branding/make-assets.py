#!/usr/bin/env python3
"""Build the bravoKVM logo and web icons from the design below.

    make-assets.py <outdir>

Runs in the build VM (Debian), which needs: fonts-inter, python3-fonttools,
libharfbuzz-bin (hb-shape, for kerning), librsvg2-bin (rsvg-convert) and
icoutils (icotool). The wordmark is set in Inter (SIL Open Font License) and
converted to outlines, so the SVGs need no font.

Output:
  bravokvm-icon.svg             the icon: monitor with "B" in Morse (-...)
  bravokvm-logo.svg             wordmark, black, for kvmd's logo.svg (the web
                                UI shows it through a grey CSS filter)
  bravokvm-logo-color.svg       wordmark for light backgrounds
  bravokvm-logo-color-dark.svg  wordmark for dark backgrounds
  web/                          drop-in replacements for kvmd's web icons
"""
import json
import os
import subprocess
import sys

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

OUT = sys.argv[1]
FONTS = "/usr/share/fonts/opentype/inter"

# Colours
SCREEN_DARK = "#2a2d31"    # monitor on light backgrounds
SCREEN_LIGHT = "#d7d9dc"   # monitor on dark backgrounds
AMBER = "#f5a524"          # the Morse code
ICON_BG = "#202225"        # kvmd's navbar colour
TEXT_DARK = "#2a2d31"
TEXT_LIGHT = "#e6e7e9"


def mark(screen, code):
    """The mark in a 60x60 box: monitor, stand, and -... on the screen."""
    return f"""<rect x="3" y="3" width="54" height="38" rx="7" fill="none" stroke="{screen}" stroke-width="6"/>
    <rect x="24" y="41" width="12" height="9" fill="{screen}"/>
    <rect x="15" y="50" width="30" height="6" rx="3" fill="{screen}"/>
    <rect x="12" y="19" width="14" height="6" rx="3" fill="{code}"/>
    <circle cx="32" cy="22" r="3.2" fill="{code}"/>
    <circle cx="40" cy="22" r="3.2" fill="{code}"/>
    <circle cx="48" cy="22" r="3.2" fill="{code}"/>"""


def text_paths(runs, x0, baseline, size, tracking):
    """Outline each (font, text) run with kerning from HarfBuzz. Returns (path data, end x)."""
    d, x = [], x0
    for font_file, text in runs:
        path = os.path.join(FONTS, font_file)
        font = TTFont(path)
        glyphset = font.getGlyphSet()
        scale = size / font["head"].unitsPerEm
        shaped = json.loads(subprocess.check_output(
            ["hb-shape", "--output-format=json", path, text], text=True))
        for g in shaped:
            pen = SVGPathPen(glyphset)
            # Font units are y-up; SVG is y-down.
            tpen = TransformPen(pen, (scale, 0, 0, -scale, x + g["dx"] * scale, baseline - g["dy"] * scale))
            glyphset[g["g"]].draw(tpen)
            d.append(pen.getCommands())
            x += g["ax"] * scale + tracking
    return " ".join(d), x


def num(v):
    return f"{v:.2f}".rstrip("0").rstrip(".")


def lockup(screen, code, text):
    words, end = text_paths([("Inter-Regular.otf", "bravo"), ("Inter-ExtraBold.otf", "KVM")],
                            x0=74, baseline=47, size=46, tracking=-0.5)
    # The trademark sign, its top level with the capitals'.
    sign, end = text_paths([("Inter-Regular.otf", "\u2122")], x0=end + 1, baseline=37, size=32, tracking=0)
    words += " " + sign
    width = num(end + 4)
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} 60" width="{width}" height="60">
  <title>bravoKVM</title>
  <g>
    {mark(screen, code)}
  </g>
  <path fill="{text}" d="{words}"/>
</svg>
"""


ICON = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">
  <title>bravoKVM</title>
  <rect width="64" height="64" rx="14" fill="{ICON_BG}"/>
  <g transform="translate(5 6) scale(0.9)">
    {mark(SCREEN_LIGHT, AMBER)}
  </g>
</svg>
"""

os.makedirs(os.path.join(OUT, "web"), exist_ok=True)
files = {
    "bravokvm-icon.svg": ICON,
    "bravokvm-logo.svg": lockup("#000000", "#000000", "#000000"),
    "bravokvm-logo-color.svg": lockup(SCREEN_DARK, AMBER, TEXT_DARK),
    "bravokvm-logo-color-dark.svg": lockup(SCREEN_LIGHT, AMBER, TEXT_LIGHT),
}
for name, svg in files.items():
    with open(os.path.join(OUT, name), "w") as f:
        f.write(svg)

web = os.path.join(OUT, "web")
icon = os.path.join(OUT, "bravokvm-icon.svg")
with open(os.path.join(web, "favicon.svg"), "w") as f:
    f.write(ICON)
with open(os.path.join(web, "logo.svg"), "w") as f:
    f.write(files["bravokvm-logo.svg"])
for name, size in [("favicon-16x16.png", 16), ("favicon-32x32.png", 32), ("favicon-48x48.png", 48),
                   ("apple-touch-icon.png", 180), ("android-chrome-192x192.png", 192)]:
    subprocess.check_call(["rsvg-convert", "-w", str(size), "-h", str(size), "-o", os.path.join(web, name), icon])
subprocess.check_call(["icotool", "-c", "-o", os.path.join(web, "favicon.ico")]
                      + [os.path.join(web, f"favicon-{s}x{s}.png") for s in (16, 32, 48)])
os.remove(os.path.join(web, "favicon-48x48.png"))
print("\n".join(sorted(os.listdir(OUT)) + ["web/" + n for n in sorted(os.listdir(web))]))
