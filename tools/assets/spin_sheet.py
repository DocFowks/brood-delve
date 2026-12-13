"""Spinning projectile sheet from an icon master: N frames of the icon rotated, one line, plus .lua sidecar.

  spin_sheet.py [--icon graphics/icons/chitin-glaive.png] [--out graphics/entity/glaive/glaive]
                [--frames 16] [--size 64] [--mod-root mod/brood-delve]

The icon is a 120x64 mip strip: its first 64x64 square is the master. Frames turn clockwise by 360/N degrees.
Made for entity/glaive-projectile (manifest field tool = tools/assets/spin_sheet.py).
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import prepare_asset as pa  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--icon", default="graphics/icons/chitin-glaive.png")
    ap.add_argument("--out", default="graphics/entity/glaive/glaive")
    ap.add_argument("--frames", type=int, default=16)
    ap.add_argument("--size", type=int, default=64)
    ap.add_argument("--fill", type=float, default=0.96, help="object diagonal / frame side")
    ap.add_argument("--mod-root", default=str(ROOT / "mod" / "brood-delve"))
    a = ap.parse_args()
    root = Path(a.mod_root)
    src = root / a.icon
    if not src.exists():
        sys.exit(f"[spin_sheet] {src} missing: generate the icon first")
    icon = Image.open(src).convert("RGBA")
    master = icon.crop((0, 0, icon.height, icon.height))
    master = master.crop(master.getbbox() or (0, 0, master.width, master.height))
    # fit the object's circumscribed circle in the frame so no rotation clips it; rotate at 2x for cleaner edges
    side = a.size * 2
    k = side * a.fill / ((master.width ** 2 + master.height ** 2) ** 0.5)
    obj = master.resize((max(1, round(master.width * k)), max(1, round(master.height * k))), Image.LANCZOS)
    big = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    big.paste(obj, ((side - obj.width) // 2, (side - obj.height) // 2), obj)
    sheet = Image.new("RGBA", (a.size * a.frames, a.size), (0, 0, 0, 0))
    for i in range(a.frames):
        fr = big.rotate(-360.0 * i / a.frames, resample=Image.BICUBIC).resize((a.size, a.size), Image.LANCZOS)
        sheet.paste(fr, (i * a.size, 0))
    out = root / (a.out + ".png")
    out.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out, optimize=True)
    pa.write_sidecar(root / (a.out + ".lua"), a.size, a.size, a.frames, (0, 0))
    print(f"written {out} ({a.frames} frames of {a.size}px) and {out.with_suffix('.lua')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
