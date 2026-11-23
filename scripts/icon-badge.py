# Draws a variant of the app icon that tells a build apart from the App Store's Atelier: the whole icon a little
# smaller inside a coloured frame, with a word in a band at the bottom. Two variants, each an app icon set of its own
# that project.yml picks per configuration (ASSETCATALOG_COMPILER_APPICON_NAME):
#   AppIconDev    Release, "Atelier Dev" (TestFlight, scripts/testflight.sh): DEV, night frame, white ink
#   AppIconLocal  Debug, "Atelier Local" (a cable install, try-local.sh, the simulators): LOCAL, amber frame, dark ink
# AppIcon itself stays the plain icon, for the App Store app later.
# Usage (from the repository root; needs Pillow: pip install pillow):
#   python3 scripts/icon-badge.py <src AppIcon.png> <font.ttf> <out.png> <WORD> <frame hex> <ink hex> [preview.png]
#   e.g. python3 scripts/icon-badge.py App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png \
#          App/Resources/Fonts/InstrumentSans/InstrumentSans-SemiBold.ttf \
#          App/Resources/Assets.xcassets/AppIconDev.appiconset/AppIcon.png DEV 12121F FFFFFF
#        … AppIconLocal.appiconset/AppIcon.png LOCAL FBBF24 0F0F1A
# The optional preview shows the icon under an iOS-like mask, full size and at Home Screen size.
import sys
from PIL import Image, ImageDraw, ImageFont

src, font_path, out, word, frame_hex, ink_hex = sys.argv[1:7]
preview = sys.argv[7] if len(sys.argv) > 7 else None
N = 1024
hexrgb = lambda h: tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))
FRAME, INK = hexrgb(frame_hex), hexrgb(ink_hex)
base = Image.open(src).convert('RGB')
F, band_top = 48, 806
img = Image.new('RGB', (N, N), FRAME)
# The whole icon, gradient included, scaled to the panel's width: no flat fill, so no seam.
w = N - 2 * F
panel = base.resize((w, w), Image.LANCZOS).crop((0, 0, w, band_top - F))
pmask = Image.new('L', panel.size, 0)
ImageDraw.Draw(pmask).rounded_rectangle((0, 0, w - 1, panel.height - 1), radius=186, fill=255,
                                        corners=(True, True, False, False))
img.paste(panel, (F, F), pmask)
d = ImageDraw.Draw(img)
# DEV's size and tracking: 150 px letters 14 px apart. A longer word (LOCAL, 574 px at that size) is scaled down,
# tracking with it, until it is no wider than MAX_W: about the mark's breadth plus a fifth, so the band stays calm and
# clear of the mask's curves while the letters stay close to DEV's height (LOCAL: 136 px).
SIZE, TRACK, MAX_W = 150, 14, 520
font = ImageFont.truetype(font_path, SIZE)
natural = sum(d.textlength(c, font=font) for c in word) + TRACK * (len(word) - 1)
scale = min(1.0, MAX_W / natural)
font = ImageFont.truetype(font_path, round(SIZE * scale))
track = TRACK * scale
widths = [d.textlength(c, font=font) for c in word]
x = (N - (sum(widths) + track * (len(word) - 1))) / 2
# Centred on the cap height of a fixed word at the word's own size, so the letters sit in the middle of the band
# (34 px kept clear of the mask's bottom curve) whatever the word.
bbox = font.getbbox('DEV')
cap_h = bbox[3] - bbox[1]
y = band_top + (N - band_top - 34 - cap_h) / 2 - bbox[1]
for c, cw in zip(word, widths):
    d.text((x, y), c, font=font, fill=INK)
    x += cw + track
img.save(out, optimize=True)

if preview:
    # The continuous-corner mask iOS applies, approximated by a rounded square (radius ≈ 22.4 % of the side), on a
    # light Home Screen-like background: the icon full size, then at 60 pt on a 3x screen (180 px).
    BG = (236, 236, 242)
    mask = Image.new('L', (N, N), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, N - 1, N - 1), radius=229, fill=255)
    masked = Image.new('RGB', (N, N), BG)
    masked.paste(img, (0, 0), mask)
    pv = Image.new('RGB', (N + 60 + 180 + 60, N), BG)
    pv.paste(masked, (0, 0))
    pv.paste(masked.resize((180, 180), Image.LANCZOS), (N + 60, (N - 180) // 2))
    pv.save(preview)
