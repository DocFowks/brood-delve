"""Mask skin (spike, lever A2 of docs/prompts/assets-nano-banana/2026-12-13-monster-variants-spec.md).

Paints a texture through a vanilla unit's mask sheets: for every frame, the mask area (the part the game tints)
is filled with the texture, anchored on the mask centroid and turned with the frame's direction, shaded by the
mask's own greys. Output = an extra layer with the mask's exact frame layout (same width/height/shift/files),
to draw on top of the vanilla layers. Vanilla files are only read; outputs stay local until approved.

  skin    --anim biter/biter-run --mask mask1 --texture <img> [--crop x0,y0,x1,y1] --out-dir <dir>
          [--strength 0.85] [--scale 0.5] [--frames 16 --directions 16 --slice 8]
  preview --anim biter/biter-run --skin-dir <dir> --out <png/gif> [--dirs 2,6] [--tint1 r,g,b,a --tint2 r,g,b,a]

FACTORIO_PATH from the environment or .dev/local.env. Usage: .dev/venv/Scripts/python -I tools/assets/mask_skin.py ...
"""
from __future__ import annotations

import argparse
import math
import re
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from style_study import factorio_gfx  # noqa: E402


def layout(lua: Path) -> dict:
    txt = lua.read_text(encoding="utf-8", errors="ignore")
    num = lambda k: int(re.search(rf"{k}\s*=\s*(\d+)", txt).group(1))  # noqa: E731
    shift = re.search(r"by_pixel\(\s*(-?[\d.]+)\s*,\s*(-?[\d.]+)\s*\)", txt)
    files = re.findall(r'"(-\d+\.png)"', txt)
    return {"width": num("width"), "height": num("height"), "line_length": num("line_length"),
            "lines_per_file": num("lines_per_file") if "lines_per_file" in txt else None,
            "shift": (float(shift.group(1)), float(shift.group(2))) if shift else (0.0, 0.0), "files": files}


def frame_index(file_i: int, row: int, col: int, lay: dict, frames: int, slice_: int) -> tuple[int, int]:
    """(direction, frame) of a cell. util.sprite_load with `slice` packs `slice` cells per line (overriding the
    sidecar's line_length), frames in order direction by direction (checked on biter run/die and spitter run
    masks: silhouettes stay consistent within a direction). Works when frames is not a multiple of slice."""
    i = (file_i * lay["lines_per_file"] + row) * slice_ + col
    return i // frames, i % frames


def tileable(img: Image.Image) -> np.ndarray:
    """Mirror-tile 2x2: seamless in both axes."""
    a = np.asarray(img.convert("RGB"), dtype=np.float32) / 255.0
    top = np.concatenate([a, a[:, ::-1]], axis=1)
    return np.concatenate([top, top[::-1]], axis=0)


def seamless(img: Image.Image) -> np.ndarray:
    """Seamless by offset blend: the borders come from the half-shifted copy (continuous across the wrap),
    the centre from the original; smooth weight in between. Tile with plain wrap afterwards."""
    a = np.asarray(img.convert("RGB"), dtype=np.float32) / 255.0
    h, w = a.shape[:2]
    shifted = np.roll(a, (h // 2, w // 2), axis=(0, 1))
    ramp = lambda n: 1 - np.abs(np.linspace(-1, 1, n, dtype=np.float32))  # noqa: E731
    wgt = np.outer(ramp(h), ramp(w))
    wgt = wgt * wgt * (3 - 2 * wgt)  # smoothstep
    wgt = np.clip(wgt * 2.2, 0, 1)[..., None]
    return wgt * a + (1 - wgt) * shifted


def save_rgba(arr: np.ndarray, dst: Path, palette: bool) -> None:
    img = Image.fromarray((np.clip(arr, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA")
    if palette:  # 256 colours with alpha: ~4x smaller files
        img = img.quantize(256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)
    img.save(dst, optimize=True)


def cmd_seamless(a) -> int:
    t = seamless(Image.open(a.texture))
    out = Path(a.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray((t * 255 + 0.5).astype(np.uint8)).save(out)
    if a.preview:
        tile = np.concatenate([np.concatenate([t, t], 1)] * 2, 0)
        Image.fromarray((tile * 255 + 0.5).astype(np.uint8)).resize((1024, 1024)).save(a.preview)
    print(f"written {out}")
    return 0


def sample(tex: np.ndarray, h: int, w: int, cx: float, cy: float, angle: float, scale: float) -> np.ndarray:
    """Texture sampled in a frame of h x w: origin at (cx, cy), rotated by angle (rad), tex px per frame px = 1/scale."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    x, y = xx - cx, (yy - cy) * 1.4  # top-down 45 deg: the body is foreshortened vertically
    c, s = math.cos(angle), math.sin(angle)
    u = (c * x + s * y) / scale
    v = (-s * x + c * y) / scale
    th, tw = tex.shape[:2]
    return tex[(v.astype(np.int64) % th), (u.astype(np.int64) % tw)]


def cmd_skin(a) -> int:
    base = factorio_gfx() / "entity"
    mask_stem = base / f"{a.anim}-{a.mask}"
    lay = layout(mask_stem.with_suffix(".lua") if mask_stem.with_suffix(".lua").exists() else Path(str(mask_stem) + ".lua"))
    src = Image.open(a.texture)
    if a.crop:
        src = src.crop(tuple(int(v) for v in a.crop.split(",")))
    tex = (np.asarray(src.convert("RGB"), dtype=np.float32) / 255.0) if a.wrap else tileable(src)
    out = Path(a.out_dir)
    out.mkdir(parents=True, exist_ok=True)
    W, H = lay["width"], lay["height"]
    total = 0
    for fi, suffix in enumerate(lay["files"]):
        m = np.asarray(Image.open(str(mask_stem) + suffix).convert("RGBA"), dtype=np.float32) / 255.0
        sheet = np.zeros_like(m)
        rows, cols = m.shape[0] // H, m.shape[1] // W
        for r in range(rows):
            for c in range(cols):
                cell = m[r * H:(r + 1) * H, c * W:(c + 1) * W]
                alpha = cell[..., 3]
                if alpha.max() < 0.05:
                    continue
                d, _f = frame_index(fi, r, c, lay, a.frames, a.slice)
                if d >= a.directions:
                    continue
                ys, xs = np.nonzero(alpha > 0.3)
                cy, cx = (ys.mean(), xs.mean()) if ys.size else (H / 2, W / 2)
                angle = 2 * math.pi * d / a.directions
                t = sample(tex, H, W, cx, cy, angle, a.scale)
                grey = cell[..., :3].mean(-1)
                shade = grey / max(grey[alpha > 0.3].mean() if ys.size else 1, 1e-3)
                rgb = np.clip(t * shade[..., None], 0, 1)
                sheet[r * H:(r + 1) * H, c * W:(c + 1) * W, :3] = rgb
                sheet[r * H:(r + 1) * H, c * W:(c + 1) * W, 3] = alpha * a.strength
        dst = out / f"{Path(a.anim).name}-skin{suffix}"
        save_rgba(sheet, dst, a.palette)
        total += dst.stat().st_size
        print(f"written {dst} ({dst.stat().st_size // 1024} KiB)")
    lua = out / f"{Path(a.anim).name}-skin.lua"
    lua.write_text("return\n{\n" f"  width = {W},\n  height = {H},\n"
                   f"  shift = util.by_pixel({lay['shift'][0]}, {lay['shift'][1]}),\n"
                   f"  line_length = {lay['line_length']},\n  filenames = {{\n"
                   + "".join(f'    "{s}",\n' for s in lay["files"])
                   + f"  }},\n  lines_per_file = {lay['lines_per_file']},\n}}\n", encoding="utf-8")
    print(f"written {lua}; total {total // 1024} KiB")
    return 0


# --------------------------------------------------------------------------- preview (approximate game composite)

def tint_t(s: str) -> np.ndarray:
    return np.array([float(v) for v in s.split(",")], dtype=np.float32)


def frames_of(stem: Path, lay: dict, frames: int, slice_: int, d: int) -> list[np.ndarray]:
    out = [None] * frames
    cache: dict[int, np.ndarray] = {}
    W, H = lay["width"], lay["height"]
    for fi, suffix in enumerate(lay["files"]):
        for r in range(lay["lines_per_file"]):
            for c in range(slice_):
                dd, f = frame_index(fi, r, c, lay, frames, slice_)
                if dd != d:
                    continue
                if fi not in cache:
                    cache[fi] = np.asarray(Image.open(str(stem) + suffix).convert("RGBA"), dtype=np.float32) / 255.0
                cell = cache[fi][r * H:(r + 1) * H, c * W:(c + 1) * W]
                if cell.shape[:2] == (H, W):
                    out[f] = cell
    return out


def over(dst: np.ndarray, src: np.ndarray, ox: int, oy: int) -> None:
    h, w = src.shape[:2]
    a = src[..., 3:]
    dst[oy:oy + h, ox:ox + w, :3] = src[..., :3] * a + dst[oy:oy + h, ox:ox + w, :3] * (1 - a)


def composite(layers: list[tuple[np.ndarray, dict]], size: tuple[int, int]) -> np.ndarray:
    """layers: (rgba frame, layout) drawn centered on the canvas with their shift (HR px = 2 x by_pixel)."""
    Wc, Hc = size
    can = np.zeros((Hc, Wc, 4), np.float32)
    can[..., :3] = np.array([88, 78, 58], np.float32) / 255.0
    can[..., 3] = 1
    for fr, lay in layers:
        h, w = fr.shape[:2]
        ox = int(Wc / 2 + 2 * lay["shift"][0] - w / 2)
        oy = int(Hc / 2 + 2 * lay["shift"][1] - h / 2)
        over(can, fr, ox, oy)
    return can


def cmd_preview(a) -> int:
    base = factorio_gfx() / "entity"
    anim = base / a.anim
    lay_b = layout(Path(str(anim) + ".lua"))
    lay_m1 = layout(Path(str(anim) + "-mask1.lua"))
    lay_m2 = layout(Path(str(anim) + "-mask2.lua"))
    skin_stem = Path(a.skin_dir) / f"{Path(a.anim).name}-skin"
    lay_s = layout(Path(str(skin_stem) + ".lua"))
    t1, t2 = tint_t(a.tint1), tint_t(a.tint2)
    dirs = [int(v) for v in a.dirs.split(",")]
    lays = (lay_b, lay_m1, lay_m2, lay_s)  # canvas fits every layer with its shift
    size = (int(max(l["width"] + 4 * abs(l["shift"][0]) for l in lays)) + 8,
            int(max(l["height"] + 4 * abs(l["shift"][1]) for l in lays)) + 8)
    rows_before, rows_after = [], []
    for d in dirs:
        B = frames_of(anim, lay_b, a.frames, a.slice, d)
        M1 = frames_of(Path(str(anim) + "-mask1"), lay_m1, a.frames, a.slice, d)
        M2 = frames_of(Path(str(anim) + "-mask2"), lay_m2, a.frames, a.slice, d)
        S = frames_of(skin_stem, lay_s, a.frames, a.slice, d)
        rb, ra = [], []
        for f in range(a.frames):
            m1 = M1[f].copy(); m1[..., :3] *= t1[:3]; m1[..., 3] *= t1[3]
            m2 = M2[f].copy()
            g = m2[..., :3]
            m2[..., :3] = np.where(g < 0.5, 2 * g * t2[:3], 1 - 2 * (1 - g) * (1 - t2[:3]))  # overlay tint
            m2[..., 3] *= t2[3]
            van = [(B[f], lay_b), (m1, lay_m1), (m2, lay_m2)]
            rb.append(composite(van, size))
            ra.append(composite(van + [(S[f], lay_s)], size))
        rows_before.append(rb); rows_after.append(ra)
    out = Path(a.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    to_img = lambda x: Image.fromarray((np.clip(x[..., :3], 0, 1) * 255).astype(np.uint8))  # noqa: E731
    step = max(1, a.frames // 4)
    W, H = size
    board = Image.new("RGB", (W * 2 * len(dirs), H * (a.frames // step)), (20, 20, 20))
    for k, d in enumerate(dirs):
        for j, f in enumerate(range(0, a.frames, step)):
            board.paste(to_img(rows_before[k][f]), (2 * k * W, j * H))
            board.paste(to_img(rows_after[k][f]), ((2 * k + 1) * W, j * H))
    board.save(out.with_suffix(".png"))
    gif = [Image.new("RGB", (W * 2 * len(dirs), H)) for _ in range(a.frames)]
    for f in range(a.frames):
        for k in range(len(dirs)):
            gif[f].paste(to_img(rows_before[k][f]), (2 * k * W, 0))
            gif[f].paste(to_img(rows_after[k][f]), ((2 * k + 1) * W, 0))
    gif[0].save(out.with_suffix(".gif"), save_all=True, append_images=gif[1:], duration=60, loop=0)
    print(f"written {out.with_suffix('.png')} and {out.with_suffix('.gif')} (pairs: vanilla | skin, directions {dirs})")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("skin", "preview"):
        p = sub.add_parser(name)
        p.add_argument("--anim", default="biter/biter-run")
        p.add_argument("--frames", type=int, default=16)
        p.add_argument("--directions", type=int, default=16)
        p.add_argument("--slice", type=int, default=8)
    s = sub.choices["skin"]
    s.add_argument("--mask", default="mask1"); s.add_argument("--texture", required=True); s.add_argument("--crop")
    s.add_argument("--out-dir", required=True); s.add_argument("--strength", type=float, default=0.85)
    s.add_argument("--scale", type=float, default=0.5)
    s.add_argument("--wrap", action="store_true", help="texture already seamless: plain wrap, no mirror tiling")
    s.add_argument("--palette", action="store_true", help="save 256-colour PNGs")
    m = sub.add_parser("seamless", help="make a texture seamless (offset blend)")
    m.add_argument("--texture", required=True); m.add_argument("--out", required=True); m.add_argument("--preview")

    p = sub.choices["preview"]
    p.add_argument("--skin-dir", required=True); p.add_argument("--out", required=True); p.add_argument("--dirs", default="2,6")
    p.add_argument("--tint1", default="0.2,0.25,0.2,1"); p.add_argument("--tint2", default="0.45,0.82,0.1,0.7")
    a = ap.parse_args()
    return {"skin": cmd_skin, "preview": cmd_preview, "seamless": cmd_seamless}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
