"""Turn generated images (Nano Banana, flat chroma background) into Factorio-ready files.

Library used by tools/assets/nano_queue.py, plus a small CLI for one-off files:
  icon   <in.png> <out.png> [--profile icon64|tech256|gui64|gui128] [--chroma #FF00FF] [--fill 0.85]
  entity <in.png> <out_stem> --tiles N [--frame 384] [--chroma #FF00FF] [--fill 1.0] [--lift 0.15]
  placeholder <out.png> --kind icon|entity [--color #RRGGBB]

Requires Pillow + numpy (.dev/venv). Usage: .dev/venv/Scripts/python -I tools/assets/prepare_asset.py <command> ...
"""
from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

TILE_PX = 64          # HR pixels per tile (sprites declared with scale = 0.5)
ALPHA_THRESHOLD = 8   # alpha below this counts as empty when trimming
PROFILES = {          # base size, mip levels (same values as assets/manifest.json "profiles")
    "icon64": (64, 4), "tech256": (256, 4), "gui64": (64, 1), "gui128": (128, 1),
    "shortcut56": (56, 2), "shortcut24": (24, 2), "thumbnail": (144, 1),
}


def hex_rgb(value: str) -> tuple[int, int, int]:
    v = value.lstrip("#")
    if len(v) != 6:
        raise argparse.ArgumentTypeError(f"bad color {value}")
    return int(v[0:2], 16), int(v[2:4], 16), int(v[4:6], 16)


# --------------------------------------------------------------------------- keying / geometry

def detect_background(img: Image.Image) -> tuple[int, int, int]:
    """Median color of a thin border strip (the generated background)."""
    a = np.asarray(img.convert("RGB"))
    b = max(4, min(a.shape[:2]) // 100)
    border = np.concatenate([a[:b].reshape(-1, 3), a[-b:].reshape(-1, 3), a[:, :b].reshape(-1, 3), a[:, -b:].reshape(-1, 3)])
    return tuple(int(v) for v in np.median(border, axis=0))


def key_out(img: Image.Image, chroma: tuple[int, int, int] | None,
            tol_lo: float = 40, tol_hi: float = 110, despill_reach: float = 1.0) -> Image.Image:
    """Soft chroma key + despill. Despill applies to soft edges, and to opaque pixels closer than
    tol_hi * despill_reach to the chroma (use > 1 only when no subject shares the chroma hue).
    chroma None -> image returned as opaque RGBA."""
    rgba = np.asarray(img.convert("RGBA"), dtype=np.float32).copy()
    if chroma is None:
        return Image.fromarray(rgba.astype(np.uint8), "RGBA")
    rgb, a = rgba[..., :3], rgba[..., 3]
    c = np.array(chroma, dtype=np.float32)
    d = np.sqrt(((rgb - c) ** 2).sum(axis=-1))
    alpha = np.clip((d - tol_lo) / (tol_hi - tol_lo), 0.0, 1.0) * a
    dom = [i for i in range(3) if chroma[i] >= 128]
    oth = [i for i in range(3) if chroma[i] < 128]
    if dom and oth:
        spill = np.clip(rgb[..., dom].min(axis=-1) - rgb[..., oth].max(axis=-1), 0, None)
        edge = (alpha < 250) | (d < tol_hi * despill_reach)
        for i in dom:
            rgb[..., i] = np.where(edge, rgb[..., i] - spill, rgb[..., i])
    rgba[..., 3] = alpha
    rgba[alpha <= 0] = 0
    return Image.fromarray(np.clip(rgba, 0, 255).astype(np.uint8), "RGBA")


def unmix_chroma(img: Image.Image, chroma: tuple[int, int, int], floor: float = 0.06) -> Image.Image:
    """Key for glowing subjects: each pixel = a * subject + (1 - a) * chroma, with the background share read
    from the chroma excess (dominant channels above the others). Semi-transparent glows keep their own
    colour instead of a chroma tint. Only for sheets where no subject shares the chroma hue."""
    rgb = np.asarray(img.convert("RGB"), dtype=np.float32)
    c = np.array(chroma, dtype=np.float32)
    dom = [i for i in range(3) if chroma[i] >= 128]
    oth = [i for i in range(3) if chroma[i] < 128]
    full = max(float(c[dom].min() - c[oth].max()), 1.0)  # excess of the background itself (actual colour)
    excess = np.clip((rgb[..., dom].min(axis=-1) - rgb[..., oth].max(axis=-1)) / full, 0, 1)
    a = 1.0 - excess
    a = np.where(a < floor, 0.0, (a - floor) / (1 - floor))
    fg = (rgb - (1.0 - a[..., None]) * c) / np.maximum(a[..., None], 1e-3)
    out = np.concatenate([np.clip(fg, 0, 255), (a * 255)[..., None]], axis=-1)
    out[a <= 0] = 0
    return Image.fromarray(out.astype(np.uint8), "RGBA")


def recolor(img: Image.Image, color: tuple[int, int, int]) -> Image.Image:
    """Same shape and shading, new hue: rgb = color * luminance / bright reference (template overlays)."""
    arr = np.asarray(img.convert("RGBA"), dtype=np.float32)
    lum = arr[..., :3] @ np.array([0.299, 0.587, 0.114], dtype=np.float32)
    opaque = arr[..., 3] > 128
    ref = np.percentile(lum[opaque], 90) if opaque.any() else 255.0
    k = np.clip(lum / max(ref, 1.0), 0, 1.6)[..., None]
    rgb = np.clip(np.array(color, dtype=np.float32) * k + np.clip(k - 1, 0, None) * 255, 0, 255)
    out = np.concatenate([rgb, arr[..., 3:]], axis=-1)
    return Image.fromarray(out.astype(np.uint8), "RGBA")


def interior_spill(img: Image.Image, chroma: tuple[int, int, int], min_spill: float = 40) -> float:
    """Fraction of the object's interior (alpha eroded away from its edges) tinted like the chroma.
    High -> the subject really has that hue (keep it); ~0 -> only the rim is contaminated."""
    keyed = key_out(img, chroma)
    a = keyed.getchannel("A").point(lambda v: 255 if v > 200 else 0)
    size = max(3, (min(img.size) // 40) | 1)
    core = np.asarray(a.filter(ImageFilter.MinFilter(size))) > 0
    if core.sum() < 50:
        return 0.0
    rgb = np.asarray(img.convert("RGB"), dtype=np.float32)
    dom = [i for i in range(3) if chroma[i] >= 128]
    oth = [i for i in range(3) if chroma[i] < 128]
    spill = rgb[..., dom].min(axis=-1) - rgb[..., oth].max(axis=-1)
    return float((spill[core] > min_spill).mean())


def alpha_bbox(img: Image.Image) -> tuple[int, int, int, int] | None:
    return img.getchannel("A").point(lambda v: 255 if v > ALPHA_THRESHOLD else 0).getbbox()


def trim(img: Image.Image) -> Image.Image:
    box = alpha_bbox(img)
    if not box:
        raise ValueError("nothing left after keying (wrong chroma, or empty cell)")
    return img.crop(box)


def fit_square(img: Image.Image, size: int, fill: float) -> Image.Image:
    target = max(1, int(size * fill))
    ratio = target / max(img.width, img.height)
    obj = img.resize((max(1, round(img.width * ratio)), max(1, round(img.height * ratio))), Image.LANCZOS)
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    canvas.paste(obj, ((size - obj.width) // 2, (size - obj.height) // 2), obj)
    return canvas


def cover_square(img: Image.Image, size: int) -> Image.Image:
    """Center-crop to a square and resize (full-bleed art: portraits, thumbnail)."""
    s = min(img.width, img.height)
    left, top = (img.width - s) // 2, (img.height - s) // 2
    return img.crop((left, top, left + s, top + s)).resize((size, size), Image.LANCZOS)


def mip_strip(master: Image.Image, base: int, levels: int) -> Image.Image:
    if levels <= 1:
        return master.resize((base, base), Image.LANCZOS)
    width = sum(max(1, base >> i) for i in range(levels))
    strip = Image.new("RGBA", (width, base), (0, 0, 0, 0))
    x = 0
    for i in range(levels):
        s = max(1, base >> i)
        strip.paste(master.resize((s, s), Image.LANCZOS), (x, 0))
        x += s
    return strip


def to_white(img: Image.Image) -> Image.Image:
    """White pictogram keeping alpha (GUI-tinted icons: shortcuts, minimap markers)."""
    a = img.getchannel("A")
    out = Image.new("RGBA", img.size, (255, 255, 255, 0))
    out.putalpha(a)
    return out


# --------------------------------------------------------------------------- grading (opt-in, families.json "grades")

def luma(rgb: np.ndarray) -> np.ndarray:
    return rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)


def saturation(rgb: np.ndarray) -> np.ndarray:
    mx, mn = rgb.max(-1), rgb.min(-1)
    return np.where(mx > 1e-6, (mx - mn) / np.maximum(mx, 1e-6), 0.0)


def grade(img: Image.Image, g: dict | None) -> Image.Image:
    """Color grade fitted to vanilla Factorio art (targets measured by tools/assets/style_study.py).
    g keys: p05/p95 = vanilla luma percentiles, strength = how far the image's own p05/p95 move toward them,
    sat = saturation factor, accent = extra gain for already-saturated pixels, light = top-left light ramp,
    warm = warm cast, smooth = softening of painted linework, feather = soft edge, grain = noise sigma.
    g None or empty -> image unchanged."""
    if not g:
        return img
    a = np.asarray(img.convert("RGBA"), dtype=np.float32) / 255.0
    rgb, alpha = a[..., :3].copy(), a[..., 3].copy()
    h, w = alpha.shape
    solid = alpha > 0.5
    if g.get("smooth"):
        r = max(0.6, h / 256 * 1.2)
        blur = np.asarray(Image.fromarray((rgb * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(r)),
                          dtype=np.float32) / 255.0
        rgb = rgb + g["smooth"] * (blur - rgb)
    lum = luma(rgb)
    if solid.sum() > 16 and "p05" in g:
        lo, hi = np.percentile(lum[solid], 5), np.percentile(lum[solid], 95)
        t = g.get("strength", 1.0)
        nlo, nhi = lo + t * (g["p05"] - lo), hi + t * (g["p95"] - hi)
        new_lum = np.clip((lum - lo) * (nhi - nlo) / max(hi - lo, 1e-3) + nlo, 0, 1)
        rgb = np.where(lum[..., None] < 1e-3, new_lum[..., None], rgb * (new_lum / np.maximum(lum, 1e-3))[..., None])
    lum = luma(rgb)[..., None]
    k = g.get("sat", 1.0) * (1 + g.get("accent", 0.0) * saturation(np.clip(rgb, 0, 1)))[..., None]
    rgb = lum + (rgb - lum) * k
    if g.get("light") and solid.any():
        ys, xs = np.nonzero(solid)
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        u = (xx - xs.min()) / max(1, np.ptp(xs)) * 0.35 + (yy - ys.min()) / max(1, np.ptp(ys)) * 0.65
        rgb = rgb * (1 + g["light"] * (0.5 - np.clip(u, 0, 1)))[..., None]
    if g.get("warm"):
        rgb = rgb * (1 + g["warm"] * np.array([0.05, 0.015, -0.07], dtype=np.float32))
    if g.get("grain"):
        rgb = rgb + np.random.default_rng(7).normal(0, g["grain"], (h, w))[..., None].astype(np.float32)
    if g.get("feather"):
        r = max(1.0, h / 256 * 3 * g["feather"])
        al = Image.fromarray((alpha * 255).astype(np.uint8)).filter(ImageFilter.MinFilter(3)).filter(ImageFilter.GaussianBlur(r))
        alpha = np.minimum(alpha, np.asarray(al, dtype=np.float32) / 255.0 * 1.15)
    out = np.concatenate([np.clip(rgb, 0, 1), np.clip(alpha, 0, 1)[..., None]], -1)
    return Image.fromarray((out * 255 + 0.5).astype(np.uint8), "RGBA")


# --------------------------------------------------------------------------- outputs

def make_png(obj: Image.Image, profile: str, fill: float, full_bleed: bool = False, white: bool = False,
             grading: dict | None = None) -> Image.Image:
    """obj = keyed cell content (RGBA). Returns the final PNG image for a png profile."""
    base, levels = PROFILES[profile]
    master_size = base * 4
    if full_bleed:  # drop a thin rim: it may still hold anti-aliased background
        t = trim(obj)
        m = max(1, int(min(t.size) * 0.02))
        master = cover_square(t.crop((m, m, t.width - m, t.height - m)), master_size)
        if profile != "thumbnail":  # GUI portraits: rounded corners (also gives the required transparency)
            mask = Image.new("L", master.size, 0)
            ImageDraw.Draw(mask).rounded_rectangle((0, 0, master_size - 1, master_size - 1), radius=master_size // 14, fill=255)
            master.putalpha(mask)
    else:
        master = fit_square(trim(obj), master_size, fill)
    if white:
        master = to_white(master)
    else:
        master = grade(master, grading)
    out = mip_strip(master, base, levels)
    return out.convert("RGB") if profile == "thumbnail" else out


def write_sidecar(path: Path, w: int, h: int, line_length: int, shift_px: tuple[float, float]) -> None:
    path.write_text(
        "return\n{\n"
        f"  width = {w},\n  height = {h},\n"
        f"  shift = util.by_pixel({shift_px[0]:g}, {shift_px[1]:g}),\n"
        f"  line_length = {line_length},\n}}\n", encoding="utf-8")


def make_sheet(obj: Image.Image, out_stem: Path, tiles: float, frame_px: tuple[int, int],
               frames: int = 1, line_length: int = 1, layers: tuple[str, ...] = ("main", "shadow", "glow"),
               fill: float = 1.0, lift: float = 0.15, glow_min: int = 200, grading: dict | None = None) -> list[Path]:
    """Entity sprite: one generated view -> main/shadow/glow layers, `frames` frames (glow pulses)."""
    obj = trim(obj)
    fw, fh = frame_px
    width_px = tiles * TILE_PX * fill
    ratio = min(width_px / obj.width, fw / obj.width, fh / obj.height)
    obj = obj.resize((max(1, round(obj.width * ratio)), max(1, round(obj.height * ratio))), Image.LANCZOS)
    main = Image.new("RGBA", (fw, fh), (0, 0, 0, 0))
    main.paste(obj, ((fw - obj.width) // 2, (fh - obj.height) // 2), obj)

    arr = np.asarray(main, dtype=np.int16)
    hi, lo = arr[..., :3].max(axis=-1), arr[..., :3].min(axis=-1)
    glow_mask = (arr[..., 3] > 128) & (hi >= glow_min) & ((hi - lo) >= 60)
    glow_arr = np.where(glow_mask[..., None], arr, 0).astype(np.uint8)
    glow = Image.fromarray(glow_arr, "RGBA")

    sil = main.getchannel("A").point(lambda v: 150 if v > 40 else 0)
    dx = int(fw * 0.07)  # vanilla shadows fall to the right of the object
    sil = sil.transform(sil.size, Image.AFFINE, (1, 0, -dx, 0, 1, 0), resample=Image.BILINEAR)
    shadow = Image.merge("LA", (Image.new("L", main.size, 0), sil.filter(ImageFilter.GaussianBlur(4))))
    main = grade(main, grading)  # after glow/shadow extraction: those layers keep the ungraded silhouette

    rows = math.ceil(frames / line_length)

    def sheet_of(frame_fn) -> Image.Image:
        mode = "LA" if frame_fn(0).mode == "LA" else "RGBA"
        sheet = Image.new(mode, (fw * line_length, fh * rows))
        for k in range(frames):
            sheet.paste(frame_fn(k), ((k % line_length) * fw, (k // line_length) * fh))
        return sheet

    def glow_frame(k: int) -> Image.Image:
        if frames == 1:
            return glow
        g = glow.copy()
        factor = 0.55 + 0.45 * math.sin(2 * math.pi * k / frames)
        g.putalpha(g.getchannel("A").point(lambda v: int(v * factor)))
        return g

    images = {"main": sheet_of(lambda k: main), "shadow": sheet_of(lambda k: shadow), "glow": sheet_of(glow_frame)}
    suffix = {"main": "", "shadow": "-shadow", "glow": "-glow"}
    lift_px = -tiles * 32 * lift  # util.by_pixel counts 32 px per tile
    out_stem.parent.mkdir(parents=True, exist_ok=True)
    written = []
    for layer in layers:
        png = out_stem.parent / f"{out_stem.name}{suffix[layer]}.png"
        images[layer].save(png, optimize=True)
        write_sidecar(png.with_suffix(".lua"), fw, fh, line_length, (8 if layer == "shadow" else 0, lift_px))
        written.append(png)
    return written


# --------------------------------------------------------------------------- CLI

def cmd_icon(a) -> None:
    obj = key_out(Image.open(a.input), a.chroma)
    out = Path(a.output)
    out.parent.mkdir(parents=True, exist_ok=True)
    make_png(obj, a.profile, a.fill).save(out, optimize=True)
    print(f"written {out}")


def cmd_entity(a) -> None:
    obj = key_out(Image.open(a.input), a.chroma)
    for p in make_sheet(obj, Path(a.output), a.tiles, (a.frame, a.frame), fill=a.fill, lift=a.lift, glow_min=a.glow_min):
        print(f"written {p} (+ .lua)")


def cmd_placeholder(a) -> None:
    img = Image.new("RGB", (1024, 1024), (255, 0, 255))
    d = ImageDraw.Draw(img)
    if a.kind == "icon":
        d.ellipse((220, 220, 800, 800), fill=a.color, outline=(30, 30, 30), width=12)
        d.rectangle((460, 300, 560, 720), fill=(240, 240, 240))
    else:
        d.ellipse((150, 300, 870, 800), fill=(70, 55, 45))
        d.ellipse((330, 430, 690, 680), fill=(15, 10, 10))
        d.ellipse((430, 500, 590, 610), fill=a.color)
    img.save(a.output)
    print(f"written {a.output}")


def main() -> int:
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    i = sub.add_parser("icon")
    i.add_argument("input"); i.add_argument("output")
    i.add_argument("--profile", default="icon64", choices=[p for p in PROFILES if p != "thumbnail"])
    i.add_argument("--chroma", type=hex_rgb, default=(255, 0, 255))
    i.add_argument("--fill", type=float, default=0.85)
    e = sub.add_parser("entity")
    e.add_argument("input"); e.add_argument("output")
    e.add_argument("--tiles", type=float, required=True)
    e.add_argument("--frame", type=int, default=384)
    e.add_argument("--chroma", type=hex_rgb, default=(255, 0, 255))
    e.add_argument("--fill", type=float, default=1.0)
    e.add_argument("--lift", type=float, default=0.15)
    e.add_argument("--glow-min", type=int, default=200)
    p = sub.add_parser("placeholder")
    p.add_argument("output")
    p.add_argument("--kind", choices=["icon", "entity"], default="icon")
    p.add_argument("--color", type=hex_rgb, default=(90, 200, 80))
    a = ap.parse_args()
    {"icon": cmd_icon, "entity": cmd_entity, "placeholder": cmd_placeholder}[a.cmd](a)
    return 0


if __name__ == "__main__":
    sys.exit(main())
