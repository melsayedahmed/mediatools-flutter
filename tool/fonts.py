"""Make the small font files in assets/fonts.

    pip install fonttools
    python tool/fonts.py <folder with IBMPlexSansArabic-*.ttf> <lucide-static folder>

Text: IBM Plex Sans Arabic (OFL), cut down to Arabic, Latin and the punctuation
the app uses. The licence reserves the name "Plex" for the original, so the cut
copy is called "MT Sans". Icons: only the Lucide (ISC) icons listed here.
"""
import json
import sys
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont

plex, lucide = Path(sys.argv[1]), Path(sys.argv[2])
root = Path(__file__).parent.parent
out = root / "assets/fonts"

TEXT = [
    *range(0x20, 0x7F), *range(0xA0, 0x100), *range(0x600, 0x700), 0x152, 0x153,
    *range(0x2010, 0x2016), *range(0x2018, 0x201F), 0x2020, 0x2022, 0x2026, 0x2039, 0x203A, 0x20AC, 0x2122, 0x2190, 0x2191, 0x2192, 0x2193, 0x2212, 0x200C, 0x200D, 0x200E, 0x200F,
]

ICONS = """
audio-lines audio-waveform captions clapperboard combine crop file-audio file-text film gauge image info languages music
rotate-cw scaling scissors scissors-line-dashed shrink sliders-horizontal sticker volume-2 volume-x
arrow-down arrow-up check chevron-down chevron-left chevron-right circle-alert circle-check clipboard-paste cloud copy download ellipsis-vertical
external-link folder folder-open house images link list-video lock message-circle moon pause pencil play plus rotate-ccw server settings
share-2 smartphone sun trash-2 x
""".split()


def cut(source: Path, target: Path, codes, name: str, shaping: bool):
    font = TTFont(source)
    if not shaping:
        for table in ("GSUB", "GPOS", "GDEF"):
            if table in font:
                del font[table]
    options = subset.Options(layout_features=["*"], name_IDs=[1, 2, 4, 6, 13, 14], hinting=False, notdef_outline=True)
    s = subset.Subsetter(options)
    s.populate(unicodes=codes)
    s.subset(font)
    for record in font["name"].names:
        if record.nameID in (1, 4):
            record.string = name
        elif record.nameID == 6:
            record.string = name.replace(" ", "")
    font.save(target)
    print(f"{target.name}: {target.stat().st_size / 1024:.0f} KB")


for weight in ("Regular", "SemiBold"):
    cut(plex / f"{weight}.ttf", out / f"text-{weight.lower()}.ttf", TEXT, "MT Sans", True)

points = json.loads((lucide / "font/codepoints.json").read_text())
missing = [i for i in ICONS if i not in points]
if missing:
    sys.exit(f"no such icons: {missing}")
cut(lucide / "font/lucide.ttf", out / "icons.ttf", [points[i] for i in ICONS], "MT Icons", False)


def camel(name: str) -> str:
    head, *rest = name.split("-")
    return head + "".join(p.capitalize() for p in rest)


# Arrows that point along the text turn round in Arabic.
TURNS = {"chevron-left", "chevron-right"}
lines = [
    "// Written by tool/fonts.py. Do not edit.",
    "import 'package:flutter/widgets.dart';",
    "",
    "/// Lucide icons (ISC licence), only the ones the app shows.",
    "abstract final class I {",
    *[f"  static const {camel(i)} = IconData(0x{points[i]:x}, fontFamily: 'Icons'{', matchTextDirection: true' if i in TURNS else ''});" for i in ICONS],
    "",
    "  /// By the name the tool list uses.",
    "  static const byName = <String, IconData>{",
    *[f"    '{i}': {camel(i)}," for i in ICONS[:23]],
    "  };",
    "}",
    "",
]
(root / "lib/core/icons.dart").write_text("\n".join(lines), encoding="utf-8", newline="\n")
