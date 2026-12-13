"""Build Factorio animations from pixelfx frame dumps (tools/fx/dump_frames.mjs).

    python -I tools/fx/build_fx.py [name ...]

Reads tools/fx/fx_spec.json and .dev/fx-dump/<name>/{color,light}.png, writes for each effect:
  mod/brood-delve/graphics/fx/<name>-glow.png + .lua   light buffer, for draw_as_glow + additive blend
  mod/brood-delve/graphics/fx/<name>.png + .lua        color buffer (only if spec "color" is set)
  mod/brood-delve/graphics/fx/index.lua                per effect: layers, frame count, duration
  .dev/fx-preview/<name>.png                           a few frames over a dark ground, to look at

The pixel-art frames are upscaled smoothly (Lanczos) and blurred so they read as soft Factorio glow
rather than chunky pixels. Sidecars follow util.sprite_load (HR, scale 0.5, 64 px per tile).
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
SPEC = ROOT / "tools" / "fx" / "fx_spec.json"
DUMP = ROOT / ".dev" / "fx-dump"
OUT = ROOT / "mod" / "brood-delve" / "graphics" / "fx"
PREVIEW = ROOT / ".dev" / "fx-preview"
PX_PER_TILE = 64          # HR sprites drawn at scale 0.5
RES = 0.375               # stored resolution vs HR: blurred glow loses nothing at reduced size (scale 0.5 / RES)
FPS = 30                  # output frame rate (pixelfx renders at 30): one frame every 2 ticks
MAX_LOOP_S = 3.0          # longer loops are cut to this window, the end cross-faded into the start
XFADE_S = 0.5             # cross-fade length for cut loops
MAX_SHEET = 4096          # sheet width/height limit we keep to
PAD = 4                   # native px kept around the union bounding box


def timeline(n: int, fps: float, loop: bool, period_s: float | None) -> tuple[list[int], int, int]:
    """Native frame indices at FPS over one output period, the cross-fade length (frames) and the
    output frame count. A loop longer than the period is cut and its next `xfade` frames are blended
    into its first ones, so the cut wraps around without a jump."""
    step = fps / FPS
    total = round(n / step)
    count = total
    if loop:
        count = min(total, round((period_s or MAX_LOOP_S) * FPS))
    xfade = round(XFADE_S * FPS) if loop and count < total else 0
    if count + xfade > total:
        xfade = max(0, total - count)
    idx = [min(n - 1, round(i * step)) for i in range(count + xfade)]
    return idx, xfade, count


def crossfade(frames: list[Image.Image], count: int, xfade: int) -> list[Image.Image]:
    out = frames[:count]
    for i in range(xfade):
        w = i / xfade  # 0 at the wrap: frame 0 continues frame count-1
        out[i] = Image.blend(frames[count + i], frames[i], w)
    return out


def frames_of(strip: Image.Image, w: int, n: int) -> list[Image.Image]:
    return [strip.crop((i * w, 0, (i + 1) * w, strip.height)) for i in range(n)]


def native(path: Path, w: int, n: int) -> list[Image.Image]:
    return frames_of(Image.open(path).convert("RGBA"), w, n)


def union_bbox(images: list[Image.Image]) -> tuple[int, int, int, int] | None:
    box = None
    for im in images:
        b = im.getchannel("A").getbbox()
        if b:
            box = b if box is None else (min(box[0], b[0]), min(box[1], b[1]), max(box[2], b[2]), max(box[3], b[3]))
    return box


def feather_mask(size: tuple[int, int], px: int) -> Image.Image | None:
    """Alpha ramp from 0 at the frame border to 255 at `px` inside (effects cut by their own frame)."""
    if not px:
        return None
    w, h = size
    col = [min(255, int(255 * min(x, w - 1 - x) / px)) for x in range(w)]
    row = [min(255, int(255 * min(y, h - 1 - y) / px)) for y in range(h)]
    m = Image.new("L", size)
    m.putdata([c * r // 255 for r in row for c in col])
    return m


def process(im: Image.Image, size: tuple[int, int], layer: dict, light: bool, mask: Image.Image | None) -> Image.Image:
    cut = layer.get("cut", 0)
    if cut and not light:  # drop translucent fills (e.g. the water body around bubbles) before scaling
        im.putalpha(im.getchannel("A").point(lambda v: 0 if v < cut else v))
    im = im.resize(size, Image.LANCZOS)
    if layer.get("blur"):
        im = im.filter(ImageFilter.GaussianBlur(layer["blur"] * RES))
    r, g, b, a = im.split()
    if light:
        # gamma > 1 drops the dim, broad light (floor pools) and keeps the bright motes
        gain, gamma = layer.get("gain", 1), layer.get("gamma", 1)
        lut = [min(255, int(255 * (v / 255) ** gamma * gain)) for v in range(256)]
        r, g, b = (c.point(lut) for c in (r, g, b))
        a = ImageChops.lighter(ImageChops.lighter(r, g), b)
    else:
        alpha = layer.get("alpha", 1)
        a = a.point(lambda v: int(v * alpha))
    if mask:
        a = ImageChops.multiply(a, mask)
    return Image.merge("RGBA", (r, g, b, a))


def pack(frames: list[Image.Image]) -> tuple[list[Image.Image], int, int]:
    """Frames in rows of `line`, split over several sheets of at most `lines_per_file` rows."""
    fw, fh = frames[0].size
    line = max(1, min(len(frames), MAX_SHEET // fw))
    rows = -(-len(frames) // line)
    per_file = max(1, min(rows, MAX_SHEET // fh))
    sheets = []
    for start in range(0, rows, per_file):
        n_rows = min(per_file, rows - start)
        sheet = Image.new("RGBA", (fw * line, fh * n_rows), (0, 0, 0, 0))
        for r in range(n_rows):
            for c in range(line):
                i = (start + r) * line + c
                if i < len(frames):
                    sheet.paste(frames[i], (c * fw, r * fh))
        sheets.append(sheet)
    return sheets, line, per_file


def sidecar(path: Path, w: int, h: int, line: int, shift: tuple[float, float], frames: int, speed: float,
            files: list[str], per_file: int) -> None:
    names = "" if len(files) == 1 else (
        "  filenames = { " + ", ".join(f'"{f}"' for f in files) + " },\n" f"  lines_per_file = {per_file},\n")
    path.write_text(
        "-- generated by tools/fx/build_fx.py\nreturn\n{\n" + names +
        f"  width = {w},\n  height = {h},\n  line_length = {line},\n  frame_count = {frames},\n"
        f"  animation_speed = {speed:.5f},\n  shift = {{ {shift[0]:.3f}, {shift[1]:.3f} }},\n  scale = {0.5 / RES:g},\n}}\n",
        encoding="utf-8")


def preview(name: str, glow: list[Image.Image], color: list[Image.Image] | None) -> None:
    show = [0, len(glow) // 4, len(glow) // 2, 3 * len(glow) // 4]
    fw, fh = glow[0].size
    sheet = Image.new("RGB", (fw * len(show), fh), (38, 30, 24))
    for j, i in enumerate(show):
        tile = Image.new("RGB", (fw, fh), (38, 30, 24))
        if color:
            tile.paste(color[i], (0, 0), color[i])
        tile = ImageChops.add(tile, glow[i].convert("RGB"))
        sheet.paste(tile, (j * fw, 0))
    PREVIEW.mkdir(parents=True, exist_ok=True)
    sheet.save(PREVIEW / f"{name}.png")


def build(fx: dict) -> dict:
    src = DUMP / fx["name"]
    meta = json.loads((src / "meta.json").read_text(encoding="utf-8"))
    w, h, n, fps, loop = meta["w"], meta["h"], meta["n"], meta["fps"], meta["loop"]
    idx, xfade, count = timeline(n, fps, loop, fx.get("period"))
    strip = native(src / "light.png", w, n)
    light = crossfade([strip[i] for i in idx], count, xfade)
    color = None
    if fx.get("color"):
        strip = native(src / "color.png", w, n)
        color = crossfade([strip[i] for i in idx], count, xfade)
    # optional native crop (wide scenes such as fireflies or fog), then the tight union box inside it
    cx0, cy0, cx1, cy1 = fx.get("crop", (0, 0, w, h))
    light = [f.crop((cx0, cy0, cx1, cy1)) for f in light]
    color = [f.crop((cx0, cy0, cx1, cy1)) for f in color] if color else None
    box = union_bbox(light + (color or []))
    if box is None:
        raise ValueError("effect draws nothing")
    cw, ch = cx1 - cx0, cy1 - cy0
    x0, y0, x1, y1 = max(0, box[0] - PAD), max(0, box[1] - PAD), min(cw, box[2] + PAD), min(ch, box[3] + PAD)
    k = fx.get("k") or fx["tiles"] * PX_PER_TILE / w  # HR px per native px
    size = (max(1, round((x1 - x0) * k * RES)), max(1, round((y1 - y0) * k * RES)))
    mask = feather_mask(size, round(fx.get("feather", 0) * RES))
    glow = [process(f.crop((x0, y0, x1, y1)), size, fx["light"], True, mask) for f in light]
    col = [process(f.crop((x0, y0, x1, y1)), size, fx["color"], False, mask) for f in color] if color else None
    # "day": the light also drawn with normal blend at partial alpha, so the effect still reads on
    # bright daylit ground where an additive glow vanishes. Merged into the color layer.
    day = fx["light"].get("day", 0)
    if day:
        lit = [g.copy() for g in glow]
        for g in lit:
            g.putalpha(g.getchannel("A").point(lambda v: int(v * day)))
        col = [Image.alpha_composite(c, g) for c, g in zip(col, lit)] if col else lit
    # the effect's origin (its ground point) lands on the entity position + spec shift
    ox, oy = meta["origin"][0] - cx0, meta["origin"][1] - cy0
    cx, cy = (x0 + x1) / 2 - ox, (y0 + y1) / 2 - oy
    shift = (fx["shift"][0] + cx * k / PX_PER_TILE, fx["shift"][1] + cy * k / PX_PER_TILE)
    duration_ticks = count / FPS * 60
    speed = FPS / 60
    OUT.mkdir(parents=True, exist_ok=True)
    for stale in OUT.glob(f"{fx['name']}.*") :  # previous layers / file splits must not linger
        stale.unlink()
    for stale in OUT.glob(f"{fx['name']}-*"):
        stale.unlink()
    for layer, suffix in ((glow, "-glow"), (col, "")):
        if not layer:
            continue
        sheets, line, per_file = pack(layer)
        files = [f"{fx['name']}{suffix}.png"] if len(sheets) == 1 else \
            [f"{fx['name']}{suffix}-{i + 1}.png" for i in range(len(sheets))]
        for sheet, f in zip(sheets, files):
            sheet.save(OUT / f, optimize=True)
        # util.sprite_load prefixes each filename with the sprite path: keep only the suffix there
        rel = [f[len(fx["name"] + suffix):] for f in files] if len(files) > 1 else files
        sidecar(OUT / f"{fx['name']}{suffix}.lua", size[0], size[1], line, shift, count, speed, rel, per_file)
    preview(fx["name"], glow, col)
    e = {"color": bool(col), "loop": loop, "frames": count, "ticks": round(duration_ticks)}
    if "swap" in fx:
        e["swap"] = round(fx["swap"] * 60)
    return e


def main(argv: list[str]) -> int:
    spec = json.loads(SPEC.read_text(encoding="utf-8"))
    index_path = OUT / "index.lua"
    index: dict[str, dict] = {}
    failed = 0
    for fx in spec["effects"]:
        if argv and fx["name"] not in argv:
            print(f"{fx['name']}: skipped")
            continue
        try:
            index[fx["name"]] = build(fx)
            e = index[fx["name"]]
            print(f"{fx['name']:26s} {e['frames']:3d} frames  {e['ticks']:4d} ticks  color={e['color']}")
        except Exception as exc:  # report every effect, fail at the end
            failed += 1
            print(f"{fx['name']}: FAILED {exc}")
    lines = ["-- generated by tools/fx/build_fx.py: pixelfx effects available as animations", "return {"]
    for name, e in index.items():
        lines.append(f'  ["{name}"] = {{ color = {str(e["color"]).lower()}, loop = {str(e["loop"]).lower()}, '
                     f'frames = {e["frames"]}, ticks = {e["ticks"]}'
                     + (f', swap = {e["swap"]}' if "swap" in e else "") + ' },')
    lines.append("}")
    if argv:
        print("partial build: index.lua not rewritten (run without names to refresh it)")
    else:
        index_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
