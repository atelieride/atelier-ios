# Draws the app icon of every Atelier theme, which the app switches to as the theme it wears changes (AppIconFeed).
# Each icon keeps Design/app-icon-ios.svg's layout (a diagonal gradient tile, a sheen from the top, depth at the
# bottom, the Λ with its drop shadow) in its theme's colours: the tile in the theme's two main colours, the Λ in its
# accent, as Atelier's Docsy icon on the Mac; light themes get a light icon.
# Writes, from the repository root:
#   Design/app-icons/<id>.svg                       every theme's icon, the source of what follows
#   Assets.xcassets/AppIcon-<id>.appiconset         the plain icon (for the App Store app, later)
#   Assets.xcassets/AppIconDev-<id>.appiconset      Release, "Atelier Dev": badged DEV by scripts/icon-badge.py
#   Assets.xcassets/AppIconLocal-<id>.appiconset    Debug, "Atelier Local": badged LOCAL
#   Assets.xcassets/AppIconPreview-<id>.imageset    the plain icon at 60 pt @3x, for Settings › Appearance › App icon
# Aurora is each build's primary icon (AppIcon, AppIconDev, AppIconLocal): it gets only its SVG and its preview.
# project.yml names the alternates each configuration ships (ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES).
# Usage: python3 scripts/theme_icons.py  (needs Pillow, pip install pillow, and rsvg-convert, brew install librsvg)
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LAMBDA = "M325.6 743.1 L512 280.9 L698.4 743.1"

# Atelier's themes, in its order. tile: the gradient's stops (top left, 55 %, bottom right); sheen: the white
# highlight's opacity at the top; depth: a shade and its opacity at the bottom; mark: the Λ, one colour or a gradient
# (from its top left to its bottom right); shadow: the Λ's drop shadow.
THEMES = [
    ("aurora", "Aurora", dict(tile=["#8B5CF6", "#C04FD0", "#EC4899"], sheen=.18, depth=("#3B0A5C", .35),
                              mark="#FFFFFF", shadow=("#3B0A5C", .35))),
    ("ember", "Ember", dict(tile=["#DC6228", "#E25453", "#E8457E"], sheen=.18, depth=("#4A1606", .35),
                            mark="#FFFFFF", shadow=("#4A1606", .35))),
    ("tide", "Tide", dict(tile=["#0D9488", "#387DBD", "#6366F1"], sheen=.18, depth=("#062A3A", .35),
                          mark="#FFFFFF", shadow=("#062A3A", .35))),
    ("daylight", "Daylight", dict(tile=["#FFFFFF", "#F4F3FA", "#E6E3F4"], sheen=0, depth=("#7C3AED", .10),
                                  mark=("#7C3AED", "#DB2777"), shadow=("#7C3AED", .25))),
    ("ink", "Minimal · Ink", dict(tile=["#2A2A2D", "#18181A", "#0C0C0D"], sheen=.10, depth=("#000000", .40),
                                  mark="#EDEDEE", shadow=("#000000", .50))),
    ("paper", "Minimal · Paper", dict(tile=["#FFFFFF", "#F7F7F6", "#EAEAE8"], sheen=0, depth=("#161617", .06),
                                      mark="#161617", shadow=("#161617", .18))),
    ("docsy", "Docsy", dict(tile=["#305BAB", "#2C54A0", "#274C94"], sheen=.14, depth=("#0A1324", .35),
                            mark="#FFB224", shadow=("#0A1324", .40))),
    ("docsy-night", "Docsy Night", dict(tile=["#1A263D", "#111A2C", "#0A1324"], sheen=.10, depth=("#000000", .40),
                                        mark="#FFB224", shadow=("#000000", .50))),
]

# The badges, as scripts/icon-badge.py draws them for the primary icons: word, frame, ink.
BADGES = [("AppIconDev", "DEV", "12121F", "FFFFFF"), ("AppIconLocal", "LOCAL", "FBBF24", "0F0F1A")]
PREVIEW = 180


def svg(spec):
    """One theme's icon, in Design/app-icon-ios.svg's layout."""
    a, m, b = spec["tile"]
    depth, depth_opacity = spec["depth"]
    shadow, shadow_opacity = spec["shadow"]
    mark, mark_def = spec["mark"], ""
    if isinstance(mark, tuple):
        mark_def = ('\n    <linearGradient id="mark" x1="325.6" y1="280.9" x2="698.4" y2="743.1" '
                    f'gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="{mark[0]}"/>'
                    f'<stop offset="1" stop-color="{mark[1]}"/></linearGradient>')
        mark = "url(#mark)"
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024" fill="none">
  <!-- Drawn by scripts/theme_icons.py: edit the script, not this file. -->
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1024" y2="1024" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="{a}"/><stop offset="0.55" stop-color="{m}"/><stop offset="1" stop-color="{b}"/></linearGradient>
    <radialGradient id="sheen" cx="310.7" cy="0" r="695.9" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#FFFFFF" stop-opacity="{spec["sheen"]}"/><stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/></radialGradient>
    <radialGradient id="depth" cx="512" cy="1118.4" r="695.9" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="{depth}" stop-opacity="{depth_opacity}"/><stop offset="1" stop-color="{depth}" stop-opacity="0"/></radialGradient>
    <filter id="shadow" x="124" y="124" width="776" height="776" filterUnits="userSpaceOnUse"><feDropShadow dx="0" dy="22.4" stdDeviation="19.9" flood-color="{shadow}" flood-opacity="{shadow_opacity}"/></filter>{mark_def}
  </defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>
  <rect width="1024" height="1024" fill="url(#sheen)"/>
  <rect width="1024" height="1024" fill="url(#depth)"/>
  <path d="{LAMBDA}" stroke="{mark}" stroke-width="99.4" stroke-linecap="round" stroke-linejoin="round" filter="url(#shadow)"/>
</svg>
'''


def contents(images):
    """An asset's Contents.json, in the compact style of the catalog's own."""
    rows = ",\n".join("    " + json.dumps(i, separators=(", ", " : ")) for i in images)
    return f'{{\n  "images" : [\n{rows}\n  ],\n  "info" : {{ "author" : "xcode", "version" : 1 }}\n}}\n'


def icon_set(folder, png):
    folder.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(png, folder / "AppIcon.png")
    (folder / "Contents.json").write_text(contents([
        {"filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]))


def main():
    from PIL import Image

    rsvg = shutil.which("rsvg-convert")
    if not rsvg:
        sys.exit("rsvg-convert not found: brew install librsvg")
    assets = ROOT / "App/Resources/Assets.xcassets"
    design = ROOT / "Design/app-icons"
    design.mkdir(parents=True, exist_ok=True)
    font = ROOT / "App/Resources/Fonts/InstrumentSans/InstrumentSans-SemiBold.ttf"
    with tempfile.TemporaryDirectory() as work:
        for tid, _, spec in THEMES:
            source = design / f"{tid}.svg"
            source.write_text(svg(spec))
            png = Path(work) / f"{tid}.png"
            subprocess.run([rsvg, "-w", "1024", "-h", "1024", "-o", png, source], check=True)
            if tid != "aurora":
                icon_set(assets / f"AppIcon-{tid}.appiconset", png)
                for prefix, word, frame, ink in BADGES:
                    badged = Path(work) / f"{prefix}-{tid}.png"
                    subprocess.run([sys.executable, ROOT / "scripts/icon-badge.py", png, font, badged, word, frame,
                                    ink], check=True)
                    icon_set(assets / f"{prefix}-{tid}.appiconset", badged)
            preview = assets / f"AppIconPreview-{tid}.imageset"
            preview.mkdir(parents=True, exist_ok=True)
            Image.open(png).convert("RGB").resize((PREVIEW, PREVIEW), Image.LANCZOS).save(
                preview / "preview.png", optimize=True)
            (preview / "Contents.json").write_text(contents([
                {"filename": "preview.png", "idiom": "universal", "scale": "3x"}]))
            print(tid)


if __name__ == "__main__":
    main()
