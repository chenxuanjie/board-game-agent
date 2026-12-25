"""Build the lightweight Web-only COLRv1 emoji subset font from the Dart catalog."""

import argparse
from pathlib import Path
import re
import shutil

from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont

REPO_ROOT = Path(__file__).resolve().parents[1]
CATALOG_PATH = REPO_ROOT / "lib/ui/shared/community/community_emoji_catalog.dart"
OUTPUT_DIR = REPO_ROOT / "web/fonts"
OUTPUT_FONT = OUTPUT_DIR / "BoardEmoji.ttf"
OUTPUT_LICENSE = OUTPUT_DIR / "OFL-NotoColorEmoji.txt"


def _is_emoji_literal(value: str) -> bool:
    if not value:
        return False
    # Exclude Chinese category labels (CJK Unified Ideographs).
    if any(0x4E00 <= ord(ch) <= 0x9FFF for ch in value):
        return False
    return any(ord(ch) > 0x2000 for ch in value)


def extract_emojis(catalog_path: Path) -> list[str]:
    source = catalog_path.read_text(encoding="utf-8")
    candidates = re.findall(r"'([^']+)'", source)
    emojis = [item for item in candidates if _is_emoji_literal(item)]
    return list(dict.fromkeys(emojis))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-font", type=Path, required=True)
    parser.add_argument("--license", type=Path)
    args = parser.parse_args()

    emojis = extract_emojis(CATALOG_PATH)
    unicodes = sorted({ord(ch) for emoji in emojis for ch in emoji})
    font = TTFont(args.source_font)
    cmap = font.getBestCmap() or {}
    missing = [
        emoji
        for emoji in emojis
        if any(ord(ch) not in cmap and ord(ch) not in (0xFE0F, 0x200D) for ch in emoji)
    ]
    if missing:
        raise SystemExit(f"Missing codepoints in source font: {missing}")

    if "SVG " in font:
        del font["SVG "]
    options = Options()
    options.layout_features = ["*"]
    options.name_IDs = ["*"]
    options.notdef_outline = True
    subsetter = Subsetter(options=options)
    subsetter.populate(unicodes=unicodes)
    subsetter.subset(font)

    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    font.save(OUTPUT_FONT)
    if args.license and args.license.is_file():
        shutil.copyfile(args.license, OUTPUT_LICENSE)

    out_font = TTFont(OUTPUT_FONT)
    out_cmap = out_font.getBestCmap() or {}
    missing_after = [
        emoji
        for emoji in emojis
        if any(ord(ch) not in out_cmap and ord(ch) not in (0xFE0F, 0x200D) for ch in emoji)
    ]
    if missing_after:
        raise SystemExit(f"Missing codepoints after subset: {missing_after}")

    size = OUTPUT_FONT.stat().st_size
    print(
        f"Built {OUTPUT_FONT.relative_to(REPO_ROOT).as_posix()}: "
        f"{len(emojis)} emojis, {len(unicodes)} codepoints, "
        f"{len(out_font.getGlyphOrder())} glyphs, {size} bytes ({size / 1024:.1f} KiB)"
    )
    print("Tables:", sorted(out_font.keys()))


if __name__ == "__main__":
    main()
