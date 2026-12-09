"""Tests for scripts/theme_icons.py and the icons it drew: python3 -I -m unittest discover -s scripts/tests"""
import json
import re
import struct
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import theme_icons  # noqa: E402

ASSETS = ROOT / "App/Resources/Assets.xcassets"


def png_size(path):
    """A PNG's width and height, from its IHDR chunk (no Pillow: the tests run isolated)."""
    data = path.read_bytes()[:24]
    assert data[:8] == b"\x89PNG\r\n\x1a\n", f"{path} is not a PNG"
    return struct.unpack(">II", data[16:24])


class ThemeIconTests(unittest.TestCase):
    def test_themes_are_atelier_s(self):
        vectors = json.loads((ROOT / "Tests/Fixtures/remote-look-vectors.json").read_text())
        self.assertEqual([(tid, name) for tid, name, _ in theme_icons.THEMES],
                         [(t["id"], t["name"]) for t in vectors["themes"]])

    def test_aurora_is_the_ios_icon(self):
        svg = (ROOT / "Design/app-icon-ios.svg").read_text()
        stops = re.search(r'<linearGradient id="bg".*?</linearGradient>', svg, re.S).group(0)
        aurora = dict((tid, spec) for tid, _, spec in theme_icons.THEMES)["aurora"]
        self.assertEqual(aurora["tile"], re.findall(r'stop-color="(#[0-9A-Fa-f]{6})"', stops))
        self.assertEqual(aurora["mark"], re.search(r'<path [^>]*stroke="(#[0-9A-Fa-f]{6})"', svg).group(1))

    def test_every_icon_set_is_there(self):
        for tid, _, _ in theme_icons.THEMES:
            for prefix in ("AppIcon", "AppIconDev", "AppIconLocal"):
                folder = ASSETS / f"{prefix}-{tid}.appiconset"
                if tid == "aurora":
                    # Aurora is each build's primary icon: no alternate of its own.
                    self.assertFalse(folder.exists(), folder)
                    continue
                contents = json.loads((folder / "Contents.json").read_text())
                self.assertEqual(contents["images"], [{"filename": "AppIcon.png", "idiom": "universal",
                                                       "platform": "ios", "size": "1024x1024"}])
                self.assertEqual(png_size(folder / "AppIcon.png"), (1024, 1024), folder)

    def test_each_build_ships_its_own_icons(self):
        # Each build's Home Screen name and icon set in project.yml, with every other theme's icon as an alternate.
        target = re.search(r"\n  Atelier:\n(.*?)\n  [A-Za-z]+:\n", (ROOT / "project.yml").read_text(), re.S).group(1)
        builds = {"Debug": ("Atelier Local", "AppIconLocal"), "Release": ("Atelier Dev", "AppIconDev"),
                  "Store": ("Atelier", "AppIcon")}
        for config, (name, primary) in builds.items():
            block = re.search(rf"\n        {config}:\n((?:          .*\n)+)", target)
            self.assertIsNotNone(block, f"no {config} configuration for the Atelier target")
            settings = dict(re.findall(r"^\s+([A-Z_a-z]+): \"?(.*?)\"?$", block.group(1), re.M))
            self.assertEqual(settings.get("INFOPLIST_KEY_CFBundleDisplayName"), name, config)
            self.assertEqual(settings.get("ASSETCATALOG_COMPILER_APPICON_NAME"), primary, config)
            alternates = sorted(f"{primary}-{tid}" for tid, _, _ in theme_icons.THEMES if tid != "aurora")
            self.assertEqual(sorted(settings.get("ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES", "").split()),
                             alternates, config)

    def test_every_preview_is_there(self):
        for tid, _, _ in theme_icons.THEMES:
            folder = ASSETS / f"AppIconPreview-{tid}.imageset"
            contents = json.loads((folder / "Contents.json").read_text())
            self.assertEqual(contents["images"], [{"filename": "preview.png", "idiom": "universal", "scale": "3x"}])
            self.assertEqual(png_size(folder / "preview.png"), (180, 180), folder)


if __name__ == "__main__":
    unittest.main()
