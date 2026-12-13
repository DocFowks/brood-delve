"""Style study: measure how far the mod's generated art is from Factorio's vanilla art, build
side-by-side boards, and prototype a color-grading post-process fitted to vanilla statistics.

  stats  [--out <json>]                         -> per-group metrics (vanilla vs mod), printed + json
  boards --out-dir <dir>                        -> comparison boards (icons, tech, entities)
  grade  --out-dir <dir> [--groups items,tech,entities] [--out <json>] -> before/after boards of the grade prototype
  fit                                           -> families.json "grades" block fitted on current assets
  refs   [--out-dir <dir>]                      -> vanilla style-reference sheets to attach to prompts
                                                   (default .dev/nano-inbox/_refs, local only: never ship them)

Vanilla path: FACTORIO_PATH from the environment, else .dev/local.env. Nothing is written into the mod.
Usage: .dev/venv/Scripts/python -I tools/assets/style_study.py <command> ...
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import prepare_asset as pa  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
MOD_GFX = ROOT / "mod" / "brood-delve" / "graphics"
SLOT_BG = (49, 48, 49)       # Factorio inventory slot grey
TECH_BG = (64, 62, 60)       # technology slot (approx.)
GROUND = (88, 78, 58)        # nauvis dirt (approx., for entity boards)


def factorio_gfx() -> Path:
    path = os.environ.get("FACTORIO_PATH")
    env_file = ROOT / ".dev" / "local.env"
    if not path and env_file.exists():
        for line in env_file.read_text(encoding="utf-8").splitlines():
            if line.startswith("FACTORIO_PATH="):
                path = line.split("=", 1)[1].strip()
    if not path:
        sys.exit("[style_study] FACTORIO_PATH missing (environment or .dev/local.env)")
    return Path(path) / "data" / "base" / "graphics"


# --------------------------------------------------------------------------- loading

def first_frame(path: Path) -> Image.Image:
    """Mip strips (WxH with W > H) -> the first HxH frame; sprites with a .lua sidecar -> frame 0."""
    img = Image.open(path).convert("RGBA")
    lua = path.with_suffix(".lua")
    if lua.exists():
        import re
        txt = lua.read_text(encoding="utf-8", errors="ignore")
        mw, mh = re.search(r"width\s*=\s*(\d+)", txt), re.search(r"height\s*=\s*(\d+)", txt)
        if mw and mh:
            return img.crop((0, 0, int(mw.group(1)), int(mh.group(1))))
    if img.width > img.height:
        img = img.crop((0, 0, img.height, img.height))
    return img


VANILLA_ICONS = ["iron-plate", "copper-plate", "steel-plate", "iron-gear-wheel", "electronic-circuit",
                 "advanced-circuit", "battery", "plastic-bar", "sulfur", "coal", "stone", "iron-ore",
                 "uranium-ore", "automation-science-pack", "military-science-pack", "poison-capsule",
                 "slowdown-capsule", "firearm-magazine", "piercing-rounds-magazine", "grenade",
                 "rocket", "explosives", "engine-unit", "flying-robot-frame", "processing-unit",
                 "low-density-structure", "solid-fuel", "uranium-fuel-cell", "radar", "small-biter"]
VANILLA_TECH = ["advanced-circuit", "battery", "military", "stronger-explosives", "physical-projectile-damage-1",
                "weapon-shooting-speed-1", "advanced-material-processing", "oil-processing", "sulfur-processing",
                "plastics", "laser", "uranium-processing", "toolbelt", "robotics", "steel-processing",
                "logistics", "rocket-fuel", "modules", "productivity-module", "effect-transmission"]


def group_files(group: str) -> list[Path]:
    v = factorio_gfx()
    if group == "v_icons":
        return [p for p in (v / "icons" / f"{n}.png" for n in VANILLA_ICONS) if p.exists()]
    if group == "v_tech":
        return [p for p in (v / "technology" / f"{n}.png" for n in VANILLA_TECH) if p.exists()]
    if group == "v_entities":
        e = v / "entity"
        names = ["spawner/spawner-idle", "crash-site-spaceship/spaceship-wreck-big-1",
                 "crash-site-spaceship/spaceship-wreck-big-2", "crash-site-spaceship/spaceship-wreck-medium-1",
                 "crash-site-chests/crash-site-chest-1", "crash-site-chests/crash-site-chest-2"]
        return [p for p in (e / f"{n}.png" for n in names) if p.exists()]
    if group == "entities":
        return [p for p in sorted((MOD_GFX / "entity").glob("*/*.png"))
                if not any(k in p.stem for k in ("shadow", "glow"))]
    if group == "items":
        return sorted((MOD_GFX / "icons").glob("*.png")) + sorted((MOD_GFX / "icons" / "relics").glob("*.png"))[:3]
    if group == "tech":
        return sorted((MOD_GFX / "technology").glob("*.png"))
    if group == "talents":
        return sorted((MOD_GFX / "gui" / "talents").glob("*/*.png"))[:20]
    if group == "affixes":
        return sorted((MOD_GFX / "gui" / "affixes").glob("*.png"))
    if group == "signals":
        return sorted((MOD_GFX / "icons" / "signal").glob("theme-*.png"))
    raise ValueError(group)


# --------------------------------------------------------------------------- metrics

def _hsv(rgb: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    mx, mn = rgb.max(-1), rgb.min(-1)
    sat = np.where(mx > 1e-6, (mx - mn) / np.maximum(mx, 1e-6), 0.0)
    return sat, mx


def luma(rgb: np.ndarray) -> np.ndarray:
    return rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)


def metrics(img: Image.Image) -> dict:
    a = np.asarray(img, dtype=np.float32) / 255.0
    rgb, alpha = a[..., :3], a[..., 3]
    solid = alpha > 0.5
    if solid.sum() < 16:
        return {}
    sat, _ = _hsv(rgb)
    lum = luma(rgb)
    s, l = sat[solid], lum[solid]
    # boundary ring (solid pixels that touch a transparent one) vs interior
    sm = Image.fromarray((solid * 255).astype(np.uint8))
    inner = np.asarray(sm.filter(ImageFilter.MinFilter(5))) > 0
    ring = solid & ~inner
    edge_ratio = float(lum[ring].mean() / max(lum[inner].mean(), 1e-3)) if inner.sum() > 16 and ring.sum() else float("nan")
    # light direction: luma-weighted centroid minus solid centroid (y down), in % of size
    ys, xs = np.nonzero(solid)
    w = lum[solid] + 1e-4
    h = img.height
    dx = float(((xs * w).sum() / w.sum() - xs.mean()) / h * 100)
    dy = float(((ys * w).sum() / w.sum() - ys.mean()) / h * 100)
    # detail: mean |laplacian| of luma inside the inner mask
    lp = np.abs(4 * lum[1:-1, 1:-1] - lum[:-2, 1:-1] - lum[2:, 1:-1] - lum[1:-1, :-2] - lum[1:-1, 2:])
    detail = float(lp[inner[1:-1, 1:-1]].mean()) if inner.sum() > 16 else float("nan")
    x0, y0, x1, y1 = img.getchannel("A").point(lambda v: 255 if v > 20 else 0).getbbox()
    return {
        "lum_mean": float(l.mean()), "lum_std": float(l.std()),
        "lum_p05": float(np.percentile(l, 5)), "lum_p95": float(np.percentile(l, 95)),
        "sat_mean": float(s.mean()), "sat_p90": float(np.percentile(s, 90)),
        "accent_frac": float((s > 0.55).mean()),
        "edge_ratio": edge_ratio,
        "light_dx": dx, "light_dy": dy,
        "detail": detail,
        "fill": float(max(x1 - x0, y1 - y0) / h), "coverage": float(solid.mean()),
        "soft_alpha": float(((alpha > 0.03) & (alpha < 0.9)).sum() / max(1, (alpha > 0.03).sum())),
    }


def group_stats(paths: list[Path], size: int) -> dict:
    rows = [metrics(first_frame(p).resize((size, size), Image.LANCZOS)) for p in paths]
    rows = [r for r in rows if r]
    keys = rows[0].keys()
    return {"n": len(rows), **{k: float(np.nanmedian([r[k] for r in rows])) for k in keys}}


GROUPS = {"v_entities": 256, "entities": 256, "v_icons": 64, "items": 64, "v_tech": 128, "tech": 128, "talents": 64, "affixes": 64, "signals": 64}


def cmd_stats(a) -> int:
    res = {g: group_stats(group_files(g), s) for g, s in GROUPS.items()}
    cols = ["n", "lum_mean", "lum_std", "lum_p05", "lum_p95", "sat_mean", "sat_p90", "accent_frac",
            "edge_ratio", "light_dx", "light_dy", "detail", "fill", "coverage", "soft_alpha"]
    print("group     " + " ".join(f"{c[:9]:>9}" for c in cols))
    for g, r in res.items():
        print(f"{g:<9} " + " ".join(f"{r[c]:9.3f}" for c in cols))
    if a.out:
        Path(a.out).write_text(json.dumps(res, indent=1), encoding="utf-8")
    return 0


# --------------------------------------------------------------------------- grading prototype

GRADE_DEFAULTS = {"strength": 0.8, "accent": 0.0, "light": 0.0, "warm": 0.0, "smooth": 0.0, "feather": 0.0,
                  "grain": 0.0, "sat": None}


def _fit(ours: dict, ref: dict, strength: float) -> dict:
    """Group-level targets pulling our median stats toward the vanilla median."""
    return {"sat": 1 + strength * (ref["sat_mean"] / max(ours["sat_mean"], 1e-3) - 1),
            "p05": ref["lum_p05"], "p95": ref["lum_p95"], "strength": strength}


def grade(img: Image.Image, p: dict, **opts) -> Image.Image:
    """Same grade as the pipeline (prepare_asset.grade), from fitted params + preset options."""
    return pa.grade(img, {**{k: v for k, v in opts.items() if v is not None}, **p})


PRESETS = {  # group -> vanilla reference group, metric size, grade options
    "items": ("v_icons", 64, {"strength": 0.8, "accent": 0.8, "light": 0.25, "warm": 0.3}),
    "tech": ("v_tech", 128, {"strength": 0.8, "accent": 0.8, "light": 0.25, "warm": 0.3}),
    "entities": ("v_entities", 256, {"strength": 0.6, "sat": 0.9, "accent": 0.0, "light": 0.3, "warm": 0.35,
                                    "smooth": 0.6, "feather": 1.0}),
}


def grade_params(group: str) -> tuple[dict, dict]:
    ref, size, opts = PRESETS[group]
    opts = {**GRADE_DEFAULTS, **opts}
    ours = group_stats(group_files(group), size)
    refs = group_stats(group_files(ref), size)
    params = _fit(ours, refs, opts["strength"])
    if opts["sat"] is not None:  # explicit saturation factor (the vanilla median can mislead, e.g. yellow wrecks)
        params["sat"] = opts["sat"]
    return params, opts


# --------------------------------------------------------------------------- boards

def _label(d: ImageDraw.ImageDraw, xy: tuple[int, int], text: str) -> None:
    d.text(xy, text, fill=(230, 230, 230))


def board(rows: list[tuple[str, list[Image.Image]]], tile: int, bg: tuple[int, int, int], out: Path,
          per_row: int = 10) -> None:
    """rows: (title, images). Each image drawn on a slot tile at `tile` px plus a half-size copy."""
    pad, title_h = 6, 16
    lines = []
    for title, imgs in rows:
        for i in range(0, max(1, len(imgs)), per_row):
            lines.append((title if i == 0 else "", imgs[i:i + per_row]))
    cw = tile + tile // 2 + 3 * pad
    W = per_row * cw + pad
    H = sum(title_h + tile + 2 * pad for _ in lines) + pad
    can = Image.new("RGB", (W, H), (28, 28, 28))
    d = ImageDraw.Draw(can)
    y = pad
    for title, imgs in lines:
        _label(d, (pad, y), title)
        y += title_h
        for k, im in enumerate(imgs):
            x = pad + k * cw
            d.rectangle((x, y, x + tile - 1, y + tile - 1), fill=bg)
            big = im.resize((tile, tile), Image.LANCZOS)
            can.paste(big, (x, y), big)
            hs = tile // 2
            d.rectangle((x + tile + pad, y, x + tile + pad + hs - 1, y + hs - 1), fill=bg)
            small = im.resize((hs, hs), Image.LANCZOS)
            can.paste(small, (x + tile + pad, y), small)
        y += tile + 2 * pad
    out.parent.mkdir(parents=True, exist_ok=True)
    can.save(out)
    print(f"[style_study] wrote {out}")


def _imgs(group: str) -> list[Image.Image]:
    return [first_frame(p) for p in group_files(group)]


def entity_board(out: Path, after: list[Image.Image] | None = None) -> None:
    vanilla = [(p.parent.name + "/" + p.stem, first_frame(p)) for p in group_files("v_entities")]
    ours = [(p.stem, first_frame(p)) for p in group_files("entities")]
    if after is not None:
        ours = [(n + " (grade)", im) for (n, _), im in zip(ours, after)]
    tile = 256
    allrows = [("vanilla", vanilla), ("brood-delve", ours[:6]), ("", ours[6:12])]
    W = 4 * (tile + 8) + 8
    H = sum(16 + tile + 8 for r in allrows if r[1]) + 8
    can = Image.new("RGB", (max(W, 6 * (tile + 8) + 8), H), GROUND)
    d = ImageDraw.Draw(can)
    y = 8
    for title, items in allrows:
        if not items:
            continue
        _label(d, (8, y), title)
        y += 16
        for k, (name, im) in enumerate(items):
            r = tile / max(im.width, im.height)
            im2 = im.resize((max(1, int(im.width * r)), max(1, int(im.height * r))), Image.LANCZOS)
            x = 8 + k * (tile + 8)
            can.paste(im2, (x, y), im2)
            _label(d, (x + 2, y + tile - 12), name[:30])
        y += tile + 8
    can.save(out)
    print(f"[style_study] wrote {out}")


def cmd_boards(a) -> int:
    out = Path(a.out_dir)
    board([("vanilla icons", _imgs("v_icons")[:20]), ("brood-delve items", _imgs("items")),
           ("brood-delve signals (themes)", _imgs("signals"))], 64, SLOT_BG, out / "icons.png")
    board([("vanilla tech", _imgs("v_tech")[:12]), ("brood-delve tech", _imgs("tech"))], 128, TECH_BG,
          out / "tech.png", per_row=6)
    board([("vanilla icons (reference)", _imgs("v_icons")[:10]), ("talents", _imgs("talents")),
           ("affixes", _imgs("affixes"))], 64, SLOT_BG, out / "gui.png")
    entity_board(out / "entities.png")
    return 0


def cmd_grade(a) -> int:
    out = Path(a.out_dir)
    report = {}
    for g in a.groups.split(","):
        p, opts = grade_params(g)
        ref, size, _ = PRESETS[g]
        before = _imgs(g)
        after = [grade(im, p, **opts) for im in before]
        if g == "entities":
            entity_board(out / "grade-entities.png", after)
        else:
            tile = 64 if g == "items" else 128
            board([(f"vanilla {ref}", _imgs(ref)[:10]), (f"{g} BEFORE", before), (f"{g} AFTER (grade)", after)],
                  tile, SLOT_BG if tile == 64 else TECH_BG, out / f"grade-{g}.png", per_row=10 if tile == 64 else 6)
        rows = [metrics(im.resize((size, size), Image.LANCZOS)) for im in after]
        report[g] = {"params": p, "options": opts,
                     "after": {k: round(float(np.nanmedian([r[k] for r in rows])), 3) for k in rows[0]}}
    print(json.dumps(report, indent=1))
    if a.out:
        Path(a.out).write_text(json.dumps(report, indent=1), encoding="utf-8")
    return 0


def cmd_refs(a) -> int:
    """Style-reference sheets of vanilla art, to attach to the Nano Banana prompts (local only, never shipped)."""
    out = Path(a.out_dir)
    out.mkdir(parents=True, exist_ok=True)
    for name, group, tile, n, cols in [("items", "v_icons", 192, 16, 4), ("tech", "v_tech", 256, 9, 3),
                                       ("entities", "v_entities", 320, 4, 2)]:
        imgs = [first_frame(p) for p in group_files(group)][:n]
        rows = (len(imgs) + cols - 1) // cols
        can = Image.new("RGB", (cols * tile, rows * tile), (128, 128, 128))
        for k, im in enumerate(imgs):
            r = tile * 0.92 / max(im.width, im.height)
            im2 = im.resize((max(1, int(im.width * r)), max(1, int(im.height * r))), Image.LANCZOS)
            x, y = (k % cols) * tile + (tile - im2.width) // 2, (k // cols) * tile + (tile - im2.height) // 2
            can.paste(im2, (x, y), im2)
        can.save(out / f"ref-{name}.png")
        print(f"[style_study] wrote {out / f'ref-{name}.png'}")
    return 0


SHEET_REF = {"entrances": ("v_entities", 256), "props": ("v_entities", 256), "tech": ("v_tech", 128),
             "items": ("v_icons", 64), "themes": ("v_icons", 64), "talents": ("v_icons", 64),
             "emblems": ("v_icons", 64), "affixes": ("v_icons", 64)}
DIST_KEYS = ["lum_std", "lum_p05", "lum_p95", "sat_mean", "accent_frac", "fill", "light_dy"]


def cmd_sheets(a) -> int:
    """Rank sheets by distance to the vanilla group of their family (z-scored on vanilla spread)."""
    sys.path.insert(0, str(Path(__file__).parent))
    import nano_queue as nq
    queue = json.loads((ROOT / "docs" / "prompts" / "assets-nano-banana" / "queue.json").read_text(encoding="utf-8"))
    ix = nq.asset_index(nq.manifest())
    cache: dict[str, tuple[dict, dict]] = {}
    graded: dict[str, tuple[dict, dict]] = {}
    rows = []
    for sh in queue["sheets"]:
        ref = SHEET_REF.get(sh["family"])
        if not ref:
            continue
        g, size = ref
        if g not in cache:
            vm = [metrics(first_frame(p).resize((size, size), Image.LANCZOS)) for p in group_files(g)]
            cache[g] = ({k: float(np.median([m[k] for m in vm])) for k in DIST_KEYS},
                        {k: float(np.std([m[k] for m in vm])) + 1e-3 for k in DIST_KEYS})
        med, sd = cache[g]
        ds = []
        for c in sh["cells"]:
            asset = ix.get(c["asset"])
            path = ROOT / "mod" / "brood-delve" / asset["path"] if asset else None
            if not path or not path.exists():
                continue
            im = first_frame(path)
            if a.graded:
                pg = {"v_icons": "items", "v_tech": "tech", "v_entities": "entities"}[g]
                if pg not in graded:
                    graded[pg] = grade_params(pg)
                im = grade(im, graded[pg][0], **graded[pg][1])
            m = metrics(im.resize((size, size), Image.LANCZOS))
            ds.append(float(np.sqrt(np.mean([((m[k] - med[k]) / sd[k]) ** 2 for k in DIST_KEYS]))))
        if ds:
            rows.append((float(np.mean(ds)), sh["id"], sh["family"], len(ds)))
    for d, sid, fam, n in sorted(rows, reverse=True):
        print(f"{sid}  {fam:<10} n={n:<3} distance={d:.2f}")
    return 0


FIT_NAMES = {"items": "vanilla_icon", "tech": "vanilla_tech", "entities": "vanilla_entity"}


def cmd_fit(a) -> int:
    """Print the families.json "grades" block fitted on the current assets vs vanilla."""
    out = {}
    for g, name in FIT_NAMES.items():
        p, opts = grade_params(g)
        block = {k: round(v, 3) for k, v in {**{k: v for k, v in opts.items() if v}, **p}.items()}
        out[name] = {"_doc": f"fitted by style_study.py fit: {g} vs {PRESETS[g][0]}", **block}
    print(json.dumps(out, indent=1))
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("stats"); s.add_argument("--out")
    b = sub.add_parser("boards"); b.add_argument("--out-dir", required=True)
    g = sub.add_parser("grade"); g.add_argument("--out-dir", required=True); g.add_argument("--out")
    g.add_argument("--groups", default="items,tech,entities")
    r = sub.add_parser("refs"); r.add_argument("--out-dir", default=str(ROOT / ".dev" / "nano-inbox" / "_refs"))
    sub.add_parser("fit")
    sh = sub.add_parser("sheets"); sh.add_argument("--graded", action="store_true", help="apply the grade preset first")
    a = ap.parse_args()
    return {"fit": cmd_fit, "sheets": cmd_sheets, "stats": cmd_stats, "boards": cmd_boards, "grade": cmd_grade, "refs": cmd_refs}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
