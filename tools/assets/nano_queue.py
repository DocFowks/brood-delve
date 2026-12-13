"""Batch workflow for generating every image asset of Brood Delve with Nano Banana.

Assets are grouped into "sheets" (a grid of several assets in ONE generated image, same style,
one flat chroma background). Commands:

  build                         -> docs/prompts/assets-nano-banana/queue.json + WORKFLOW.md (prompts)
  process [--sheets S01,S02]    -> slice every sheet image found in the inbox, key, size, write into the mod,
                                   validate, write review boards (<inbox>/_review/Sxx.png)
  single <asset_id> <image>     -> redo one asset from a single-object image
  prompt <asset_id>             -> print a single-asset prompt (to redo one asset)
  selftest                      -> fake sheets through the whole chain into a temp mod root, validated

Inbox: --inbox or BD_NANO_INBOX, default .dev/nano-inbox. Files named Sxx*.png map to sheet Sxx;
other images are assigned, oldest first, to the sheets still missing (download order = queue order).
Mod root: --mod-root or BD_MOD_ROOT, default mod/brood-delve.
"""
from __future__ import annotations

import argparse
import importlib.util
import json
import math
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import prepare_asset as pa  # noqa: E402

REPO = Path(__file__).resolve().parents[2]
ASSET_DIR = REPO / "docs" / "prompts" / "2026-12-12-brood-delve" / "assets"
OUT_DIR = REPO / "docs" / "prompts" / "assets-nano-banana"
FAMILIES = OUT_DIR / "families.json"
LOCAL_SIZE = 1024  # px of local tool inputs (textures), square
QUEUE = OUT_DIR / "queue.json"
WORKFLOW = OUT_DIR / "2026-12-12-workflow-all-assets.md"
IMAGE_EXT = {".png", ".jpg", ".jpeg", ".webp"}
ASPECTS = ["1:1", "4:3", "3:4", "3:2", "2:3", "16:9", "9:16", "5:4", "4:5", "21:9"]
INTERIOR_SPILL_MAX = 0.015  # above: the subject itself has the background hue -> gentle despill only
FULL_DESPILL = 99.0         # despill every tinted pixel (subject free of the background hue)
MIN_MASTER = {"icon64": 192, "tech256": 512, "gui64": 192, "gui128": 320, "shortcut56": 160, "shortcut24": 96, "thumbnail": 288}


def load_json(p: Path) -> dict:
    return json.loads(p.read_text(encoding="utf-8"))


def manifest() -> dict:
    return load_json(ASSET_DIR / "manifest.json")


def validator():
    spec = importlib.util.spec_from_file_location("validate_assets", ASSET_DIR / "validate_assets.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


# --------------------------------------------------------------------------- queue building

def clean_subject(text: str) -> str:
    t = re.sub(r"Factorio[- ]style |Factorio ", "", text)
    t = re.sub(r"\s*(,\s*)?(flat pictogram )?(on )?(a )?(fully )?transparent( background)?", "", t)
    t = re.sub(r"\s*\(overlay layer\)|\s*\(tinted in GUI\)", "", t)
    t = re.sub(r",?\s*\d+x\d+ tiles?", "", t)
    t = re.sub(r",\s*,", ",", t).strip(" ,")
    return t


def family_of(asset: dict, fams: list[dict]) -> dict | None:
    for f in fams:
        if any(asset["id"].startswith(p) for p in f.get("match_ids", [])) or asset["profile"] in f.get("match_profiles", []):
            return f
    return None


def conflicts(text: str, cfg: dict, chroma: str) -> int:
    low = text.lower()
    return sum(1 for w in cfg["chromas"][chroma]["conflicts"] if w in low)


def best_chroma(subjects: list[str], cfg: dict) -> tuple[str, int]:
    scores = [(sum(conflicts(s, cfg, c) > 0 for s in subjects), i, c) for i, c in enumerate(cfg["chroma_preference"])]
    score, _, chroma = min(scores)
    return chroma, score


def grid_for(n: int) -> tuple[int, int, str]:
    cols = max(1, math.ceil(math.sqrt(n)))
    rows = math.ceil(n / cols)
    ratio = cols / rows
    aspect = min(ASPECTS, key=lambda a: abs(math.log((int(a.split(":")[0]) / int(a.split(":")[1])) / ratio)))
    return cols, rows, aspect


def build_queue(fresh: bool = False) -> dict:
    """Group manifest assets into sheets. Incremental by default: sheets of the existing queue.json keep
    their id and cells (already generated images stay mapped); only assets in no existing sheet are packed
    into new sheets, numbered after the last one. fresh=True repacks everything from S01."""
    cfg, man = load_json(FAMILIES), manifest()
    fams = cfg["families"]
    ids = {a["id"] for a in man["assets"]}
    kept: list[dict] = []
    if not fresh and QUEUE.exists():
        for old in load_json(QUEUE)["sheets"]:
            cells = [c for c in old["cells"] if c["asset"] in ids]
            if len(cells) != len(old["cells"]):
                print(f"  ! {old['id']}: {len(old['cells']) - len(cells)} asset(s) left the manifest (cells kept as they were)")
            fam = next((f for f in fams if f["name"] == old["family"]), {})
            for c in old["cells"]:  # subjects follow the manifest (a sharpened prompt reaches `prompt`/`single`)
                src = next((a for a in man["assets"] if a["id"] == c["asset"]), None)
                if src and not fam.get("cell_label"):
                    c["subject"] = cfg["subjects"].get(src["id"]) or clean_subject(src["prompt"])
            kept.append(old)
    placed = {c["asset"] for s in kept for c in s["cells"]}
    by_family: dict[str, list[dict]] = {f["name"]: [] for f in fams}
    skipped = []
    for a in man["assets"]:
        if a["id"] in placed:
            continue
        if a.get("tool"):  # produced by another tool from a generated asset (e.g. spin_sheet.py)
            continue
        if a["id"] in cfg["derived"]:
            continue
        if man["profiles"][a["profile"]]["kind"] == "ogg":
            skipped.append(a["id"])
            continue
        f = family_of(a, fams)
        if f is None:
            raise SystemExit(f"[nano_queue] no family for {a['id']} ({a['profile']}): edit families.json")
        subject = cfg["subjects"].get(a["id"]) or clean_subject(a["prompt"])
        if f.get("cell_label"):
            subject = f["cell_label"]
        by_family[f["name"]].append({"asset": a["id"], "subject": subject})
    for la in cfg.get("local_assets", []):  # tool inputs (not shipped, not in the manifest): e.g. skin textures
        if la["id"] not in placed:
            by_family[la["family"]].append({"asset": la["id"], "subject": la["subject"]})
    sheets = kept
    for f in fams:
        cells = by_family[f["name"]]
        if not cells:
            continue
        if f.get("sort_by_chroma"):
            cells.sort(key=lambda c: best_chroma([c["subject"]], cfg)[0])
        k = math.ceil(len(cells) / f["per_sheet"])
        size = math.ceil(len(cells) / k)
        for i in range(k):
            chunk = cells[i * size:(i + 1) * size]
            cols, rows, aspect = grid_for(len(chunk))
            if f.get("no_chroma"):
                chroma, score = None, 0
            else:
                chroma, score = best_chroma([c["subject"] for c in chunk] + [cfg["styles"][f["style"]], f.get("shared_subject", "")], cfg)
            sheets.append({"id": f"S{len(sheets) + 1:02d}", "family": f["name"], "cols": cols, "rows": rows,
                           "aspect": aspect, "chroma": chroma, "chroma_conflicts": score, "cells": chunk})
    q = {"sheets": sheets, "skipped_audio": skipped, "derived": cfg["derived"]}
    for s in sheets:
        s["prompt"] = sheet_prompt(s, cfg)
    return q


def sheet_prompt(s: dict, cfg: dict) -> str:
    fam = next(f for f in cfg["families"] if f["name"] == s["family"])
    style = cfg["styles"][fam["style"]]
    n, cols, rows = len(s["cells"]), s["cols"], s["rows"]
    lines = [f"[{s['id']}] Create ONE image, aspect ratio {s['aspect']}, highest resolution available."]
    if n == 1 and fam.get("no_chroma"):
        lines += [style, f"Subject: {s['cells'][0]['subject']}.", "No text, no logo, no watermark."]
        return "\n".join(lines)
    ch = cfg["chromas"][s["chroma"]]
    lines.append(f"Layout: a strict grid of {cols} columns x {rows} rows, {n} separate assets, one per cell."
                 if n > 1 else "Layout: one single asset, centered.")
    lines.append(f"Background: perfectly flat, uniform pure {ch['name']} ({ch['hex']}) everywhere, including between "
                 "cells: no gradient, no texture, no ground, no grid lines, no labels, no shadow on the background.")
    if fam.get("full_bleed"):
        lines.append("Each cell is a square painting filling its cell; cells are separated by background gutters "
                     "at least 4% of the image width.")
    else:
        lines.append(cfg["cell_rule"])
    lines.append("Same art style, lighting, scale and level of detail in every cell. " + style)
    if fam.get("shared_subject"):
        lines.append(f"Every cell shows {fam['shared_subject']}" + ("; per cell:" if n > 1 else ""))
    if n > 1:
        lines.append("Cells, left to right, then top to bottom:")
    for i, c in enumerate(s["cells"], 1):
        lines.append(f"{i}. {c['subject']}" if n > 1 else f"Subject: {c['subject']}")
    if cols * rows > n:
        lines.append(f"Leave the last {cols * rows - n} cell(s) completely empty (background only).")
    lines.append("No text, letters, numbers, logo or watermark anywhere in the image.")
    return "\n".join(lines)


def single_prompt(asset_id: str) -> str:
    cfg = load_json(FAMILIES)
    q = load_json(QUEUE)
    for s in q["sheets"]:
        for c in s["cells"]:
            if c["asset"] == asset_id:
                one = dict(s, cells=[c], cols=1, rows=1, aspect="1:1")
                return sheet_prompt(one, cfg)
    raise SystemExit(f"[nano_queue] {asset_id} not in queue (run build)")


def write_workflow(q: dict) -> None:
    total = sum(len(s["cells"]) for s in q["sheets"]) + len(q["derived"])
    rules = (
        "You are my asset artist for a game mod. You will generate a numbered series of images, ONE image per "
        "message, in the order of the list below. Rules for every image:\n"
        "- Follow the sheet text exactly: grid size, aspect ratio, cell order, background color.\n"
        "- The background must be a perfectly flat pure color (the chroma key given per sheet) so I can cut the "
        "assets out: no gradient, no floor, no drop shadow on it, no grid lines, no labels.\n"
        "- Keep one consistent art direction across the whole series (match the attached reference screenshot "
        "and the images you already made in this conversation).\n"
        "- Never write text, numbers or letters inside the images.\n"
        "- Generate ONLY sheet S01 now. After each image, stop and wait. When I write \"next\", generate the next "
        "sheet of the list. When I write \"redo Sxx: <remark>\", regenerate that sheet taking the remark into "
        "account, then wait again.\n\nTHE LIST:\n")
    queue_text = rules + "\n\n".join(s["prompt"] for s in q["sheets"])
    md = [
        "# Workflow Nano Banana 3 : générer tous les assets d'affilée",
        "",
        "> Fichier généré par `tools/assets/nano_queue.py build` depuis le manifest et "
        "[families.json](families.json) : ne pas éditer à la main (modifier families.json puis relancer build).",
        "",
        f"**{len(q['sheets'])} images à générer** pour **{total} assets** (planches de plusieurs assets par image : "
        "même style garanti, beaucoup moins de générations). Sons exclus (Nano Banana ne fait que des images) : "
        f"{len(q['skipped_audio'])} sons optionnels, vanilla en attendant.",
        "",
        "## 1. Préparer",
        "- Nouvelle conversation Gemini, modèle image Nano Banana 3, **résolution maximale (4K si proposée)**.",
        "- Joindre une capture du jeu comme référence de style : `.dev/client-write-data/script-output/bd-m1-preview.png` "
        "(produite par `tools/factorio_rcon.py capture`).",
        "- Dossier de réception : `.dev/nano-inbox/` (ou variable `BD_NANO_INBOX`).",
        "",
        "## 2. Générer d'affilée",
        "1. Coller le **prompt maître** (section 5) avec la capture jointe : Nano Banana produit S01.",
        "2. Télécharger l'image dans le dossier de réception, puis écrire `next`. Répéter jusqu'à la dernière planche.",
        "3. Garder l'ordre de téléchargement (le script associe les fichiers non renommés aux planches dans l'ordre). "
        "Une planche refaite plus tard : la renommer `Sxx.png`.",
        "4. Si le modèle dérive (mauvais fond, mauvaise grille, texte dans l'image) : `redo Sxx: <remarque>`, ou coller "
        "le bloc de la planche (section 6) seul dans une nouvelle conversation.",
        "",
        "## 3. Intégrer tout d'un coup",
        "```powershell",
        ".dev/venv/Scripts/python -I tools/assets/nano_queue.py process",
        "```",
        "Découpe chaque planche, retire le fond, recadre, fabrique les mipmaps / couches ombre et lueur, écrit dans "
        "`mod/brood-delve/graphics/...`, valide contre le manifest et dessine une planche de contrôle par image dans "
        "`.dev/nano-inbox/_review/` (fond en damier). Relancer après chaque nouvel envoi : les fichiers sont réécrits.",
        "",
        "## 4. Corriger un seul asset",
        "```powershell",
        ".dev/venv/Scripts/python -I tools/assets/nano_queue.py prompt gui/bd-affix-darkness",
        "```",
        "Générer l'image avec ce prompt (un seul objet), puis :",
        "```powershell",
        ".dev/venv/Scripts/python -I tools/assets/nano_queue.py single gui/bd-affix-darkness <image.png>",
        "```",
        "Activation en jeu : les entrées de tanière et les icônes de thème s'activent avec `custom_sprite` / "
        "`theme_signals` dans `mod/brood-delve/prototypes/config/lairs.lua` (le script le rappelle quand les 6 sont "
        "présentes) ; les autres assets sont branchés par les jalons qui les utilisent.",
        "",
        "## 5. Prompt maître (copier tout le bloc)",
        "```text",
        queue_text,
        "```",
        "",
        "## 6. Planches une par une (secours)",
        "| Planche | Famille | Grille | Fond | Assets |",
        "|---|---|---|---|---|",
    ]
    for s in q["sheets"]:
        warn = f" ⚠ {s['chroma_conflicts']} sujet(s) proches du fond" if s["chroma_conflicts"] else ""
        md.append(f"| {s['id']} | {s['family']} | {s['cols']}×{s['rows']} ({s['aspect']}) | "
                  f"{s['chroma'] or 'aucun'}{warn} | {', '.join(c['asset'].split('/')[-1] for c in s['cells'])} |")
    for s in q["sheets"]:
        md += ["", f"### {s['id']} — {s['family']}", "```text", s["prompt"], "```"]
    WORKFLOW.write_text("\n".join(md) + "\n", encoding="utf-8")


def cmd_build(a) -> int:
    q = build_queue(fresh=getattr(a, "fresh", False))
    QUEUE.write_text(json.dumps(q, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    write_workflow(q)
    n = sum(len(s["cells"]) for s in q["sheets"])
    print(f"{len(q['sheets'])} sheets, {n} assets (+{len(q['derived'])} derived), {len(q['skipped_audio'])} audio skipped")
    for s in q["sheets"]:
        print(f"  {s['id']} {s['family']:<10} {s['cols']}x{s['rows']} {s['aspect']:<5} {s['chroma'] or '-':<8} "
              f"{len(s['cells'])} cells{'  conflicts=' + str(s['chroma_conflicts']) if s['chroma_conflicts'] else ''}")
    print(f"written {QUEUE.relative_to(REPO)} and {WORKFLOW.relative_to(REPO)}")
    return 0


# --------------------------------------------------------------------------- processing

def split_points(occ: np.ndarray, parts: int) -> list[int]:
    """Cut positions along one axis: lowest-occupancy line near each expected boundary."""
    n = len(occ)
    cuts = [0]
    step = n / parts
    for j in range(1, parts):
        exp = int(j * step)
        lo, hi = max(1, int(exp - 0.2 * step)), min(n - 1, int(exp + 0.2 * step))
        window = occ[lo:hi]
        best = np.flatnonzero(window == window.min())
        cuts.append(lo + int(best[np.argmin(np.abs(best + lo - exp))]))
    cuts.append(n)
    return cuts


def sheet_chroma(img: Image.Image, sheet: dict, cfg: dict, warnings: list[str]) -> tuple[tuple[int, int, int] | None, float]:
    """Background actually used by the image (may differ from the queue) and despill reach for it."""
    if not sheet["chroma"]:
        return None, 1.0
    bg = pa.detect_background(img)
    name, dist = min(((n, math.dist(bg, pa.hex_rgb(c["hex"]))) for n, c in cfg["chromas"].items()), key=lambda t: t[1])
    if dist > 80:
        warnings.append(f"{sheet['id']}: background {bg} is not a known chroma, keying with the queue's {sheet['chroma']}")
        name = sheet["chroma"]
    elif name != sheet["chroma"]:
        warnings.append(f"{sheet['id']}: background is {name}, queue asked {sheet['chroma']} (keying with {name})")
    return pa.hex_rgb(cfg["chromas"][name]["hex"]), name


def slice_sheet(img: Image.Image, sheet: dict, warnings: list[str] | None = None) -> list[Image.Image]:
    cfg = load_json(FAMILIES)
    chroma, name = sheet_chroma(img, sheet, cfg, warnings if warnings is not None else [])
    keyed = pa.key_out(img, chroma)  # neutral key, only used to find the grid
    if sheet["cols"] * sheet["rows"] == 1:
        boxes = [(0, 0, img.width, img.height)]
    else:
        alpha = np.asarray(keyed.getchannel("A")) > pa.ALPHA_THRESHOLD
        xs = split_points(alpha.sum(axis=0), sheet["cols"])
        ys = split_points(alpha.sum(axis=1), sheet["rows"])
        boxes = [(xs[c], ys[r], xs[c + 1], ys[r + 1]) for r in range(sheet["rows"]) for c in range(sheet["cols"])]
    if chroma is None:
        return [keyed.crop(b) for b in boxes]
    fam = next((f for f in cfg["families"] if f["name"] == sheet["family"]), {})
    if fam.get("unmix"):  # glowing subjects, none sharing the chroma hue: background share -> alpha
        bg = pa.detect_background(img)  # measured, not the nominal hex: keeps the cells free of haze
        return [pa.unmix_chroma(img.crop(b), bg) for b in boxes]
    cells = []
    for b in boxes:
        crop = img.crop(b)
        reach = 1.0 if pa.interior_spill(crop, chroma) > INTERIOR_SPILL_MAX else FULL_DESPILL
        cells.append(pa.key_out(crop, chroma, despill_reach=reach))
    return cells


def asset_index(man: dict) -> dict:
    return {a["id"]: a for a in man["assets"]}


def family_grade(fam: dict, cfg: dict) -> dict | None:
    """families.json: a family opts in with "grade": "<name of a cfg['grades'] entry>"."""
    name = fam.get("grade")
    if not name:
        return None
    if name not in cfg.get("grades", {}):
        raise SystemExit(f"[nano_queue] family {fam['name']}: unknown grade '{name}' (families.json 'grades')")
    return {k: v for k, v in cfg["grades"][name].items() if not k.startswith("_")}


def write_asset(obj: Image.Image, asset: dict, fam: dict, mod_root: Path, warnings: list[str]) -> Path:
    target = mod_root / asset["path"]
    box = pa.alpha_bbox(obj)
    if not box:
        raise ValueError("empty cell")
    side = max(box[2] - box[0], box[3] - box[1])
    if asset["profile"] == "sheet":
        need = asset["tiles"][0] * pa.TILE_PX * fam.get("fill", 1.0)
        if side < need / 1.25:
            warnings.append(f"{asset['id']}: object {side}px, sprite needs ~{int(need)}px (upscaled)")
        pa.make_sheet(obj, target, asset["tiles"][0], tuple(asset["frame_px"]), asset["frames"],
                      asset["line_length"], tuple(asset["layers"]), fill=fam.get("fill", 1.0),
                      grading=fam.get("_grading"))
        return Path(str(target) + ".png")
    if side < MIN_MASTER.get(asset["profile"], 0):
        warnings.append(f"{asset['id']}: object {side}px < {MIN_MASTER[asset['profile']]}px recommended (generate larger)")
    target.parent.mkdir(parents=True, exist_ok=True)
    pa.make_png(obj, asset["profile"], fam.get("fill", 0.85), fam.get("full_bleed", False),
                fam.get("white", False) or asset["profile"].startswith("shortcut"),
                grading=fam.get("_grading")).save(target, optimize=True)
    return target


def checker(size: int) -> Image.Image:
    bg = Image.new("RGB", (size, size), (200, 200, 200))
    d = ImageDraw.Draw(bg)
    for y in range(0, size, 16):
        for x in range(0, size, 16):
            if (x // 16 + y // 16) % 2:
                d.rectangle((x, y, x + 15, y + 15), fill=(150, 150, 150))
    return bg


def review_board(paths: list[tuple[str, Path]], out: Path) -> None:
    tile, label = 192, 18
    cols = min(4, len(paths))
    rows = math.ceil(len(paths) / cols)
    board = Image.new("RGB", (cols * tile, rows * (tile + label)), (40, 40, 40))
    d = ImageDraw.Draw(board)
    for i, (aid, p) in enumerate(paths):
        x, y = (i % cols) * tile, (i // cols) * (tile + label)
        im = Image.open(p).convert("RGBA")
        if im.width > im.height * 1.3 and "graphics/entity" not in p.as_posix():
            im = im.crop((0, 0, im.height, im.height))  # first mip level only
        im.thumbnail((tile - 8, tile - 8), Image.LANCZOS)
        cell = checker(tile)
        cell.paste(im, ((tile - im.width) // 2, (tile - im.height) // 2), im)
        board.paste(cell, (x, y))
        d.text((x + 4, y + tile + 3), aid.split("/")[-1][:30], fill=(230, 230, 230))
    out.parent.mkdir(parents=True, exist_ok=True)
    board.save(out)


def map_inbox(inbox: Path, sheets: list[dict]) -> dict[str, Path]:
    files = [p for p in inbox.iterdir() if p.is_file() and p.suffix.lower() in IMAGE_EXT]
    ids = [s["id"] for s in sheets]
    named, loose = {}, []
    for p in files:
        m = re.match(r"(?i)(s\d{2})(?!\d)", p.stem)
        if m and m.group(1).upper() in ids:
            named[m.group(1).upper()] = p
        else:
            loose.append(p)
    loose.sort(key=lambda p: p.stat().st_mtime)
    missing = [i for i in ids if i not in named]
    for sid, p in zip(missing, loose):
        named[sid] = p
    for p in loose[len(missing):]:
        print(f"  ! extra file ignored: {p.name}")
    return named


def process(inbox: Path, mod_root: Path, only: set[str] | None = None) -> int:
    q, man, cfg = load_json(QUEUE), manifest(), load_json(FAMILIES)
    assets = asset_index(man)
    fams = {f["name"]: {**f, "_grading": family_grade(f, cfg)} for f in cfg["families"]}
    val = validator()
    mapping = map_inbox(inbox, q["sheets"])
    written: dict[str, Path] = {}
    warnings: list[str] = []
    failed = 0
    for s in q["sheets"]:
        if only and s["id"] not in only:
            continue
        src = mapping.get(s["id"])
        if not src:
            continue
        img = Image.open(src)
        exp = s["cols"] / s["rows"]
        got = img.width / img.height
        note = f"  (aspect {got:.2f}, expected ~{exp:.2f})" if abs(math.log(got / exp)) > 0.25 and len(s["cells"]) > 1 else ""
        print(f"{s['id']} <- {src.name}{note}")
        cells = slice_sheet(img, s, warnings)
        fam = fams[s["family"]]
        board = []
        template = next((i for i, c in enumerate(s["cells"]) if c["asset"] == fam.get("template")), None)
        for i, c in enumerate(s["cells"]):
            if c["asset"].startswith("local/"):  # tool input: full-res square master into <inbox>/_local/
                out = inbox / "_local" / (c["asset"].split("/", 1)[1] + ".png")
                out.parent.mkdir(parents=True, exist_ok=True)
                t = pa.trim(cells[i])
                m = max(1, int(min(t.size) * 0.02))
                pa.cover_square(t.crop((m, m, t.width - m, t.height - m)), LOCAL_SIZE).convert("RGB").save(out)
                board.append((c["asset"], out))
                print(f"  local {c['asset']} -> {out}")
                continue
            if c["asset"] not in assets:  # left the manifest: its cell stays in the grid, nothing is written
                print(f"  - {c['asset']}: not in the manifest any more, skipped")
                continue
            asset = assets[c["asset"]]
            obj = cells[i]
            if template is not None:  # template recolored too: removes any chroma fringe it kept
                key = c["asset"].split("rarity-")[-1]
                obj = pa.recolor(cells[template], pa.hex_rgb(man["style"][fam["template_colors"]][key]))
            try:
                path = write_asset(obj, asset, fam, mod_root, warnings)
            except ValueError as e:
                failed += 1
                print(f"  FAIL {c['asset']}: {e}")
                continue
            written[c["asset"]] = path
            board.append((c["asset"], path))
            for derived, source in q["derived"].items():
                if source == c["asset"]:
                    written[derived] = write_asset(cells[i], assets[derived], fam, mod_root, warnings)
                    board.append((derived, written[derived]))
        for extra in cells[len(s["cells"]):]:
            if pa.alpha_bbox(extra):
                warnings.append(f"{s['id']}: an empty cell contains something (grid misread? check the review board)")
        review_board(board, inbox / "_review" / f"{s['id']}.png")
    # validation of what was written
    for aid, path in written.items():
        a = assets[aid]
        prof = man["profiles"][a["profile"]]
        errs = val.check_sheet(mod_root / a["path"], a) if prof["kind"] == "sheet" else val.check_png(path, prof)
        if errs:
            failed += 1
            print(f"  INVALID {aid}: {'; '.join(errs)}")
    for w in warnings:
        print(f"  ! {w}")
    done = set(written)
    for prefix, switch in (("entity/lair-entrance-", "custom_sprite"), ("signal/bd-theme-", "theme_signals")):
        group = [a for a in assets if a.startswith(prefix)]
        if group and all((mod_root / assets[a]["path"]).exists() or Path(str(mod_root / assets[a]["path"]) + ".png").exists() for a in group):
            print(f"  -> all {len(group)} '{prefix}' present: set {switch} = true in prototypes/config/lairs.lua")
    total = sum(len(s["cells"]) for s in q["sheets"]) + len(q["derived"])
    print(f"\n{len(done)}/{total} assets written, {failed} failed, {len(warnings)} warning(s); "
          f"review boards in {inbox / '_review'}")
    return 1 if failed else 0


def cmd_process(a) -> int:
    inbox = Path(a.inbox)
    if not inbox.exists():
        inbox.mkdir(parents=True)
        print(f"created empty inbox {inbox}: put the downloaded images there")
        return 0
    only = set(x.strip().upper() for x in a.sheets.split(",")) if a.sheets else None
    return process(inbox, Path(a.mod_root), only)


def cmd_single(a) -> int:
    q, man, cfg = load_json(QUEUE), manifest(), load_json(FAMILIES)
    sheet = next((s for s in q["sheets"] if any(c["asset"] == a.asset for c in s["cells"])), None)
    if not sheet:
        raise SystemExit(f"[nano_queue] {a.asset} not in queue")
    one = dict(sheet, cols=1, rows=1)
    warnings: list[str] = []
    obj = slice_sheet(Image.open(a.image), one, warnings)[0]
    fam = next(f for f in cfg["families"] if f["name"] == sheet["family"])
    fam = {**fam, "_grading": family_grade(fam, cfg)}
    assets = asset_index(man)
    path = write_asset(obj, assets[a.asset], fam, Path(a.mod_root), warnings)
    for derived, source in q["derived"].items():
        if source == a.asset:
            write_asset(obj, assets[derived], fam, Path(a.mod_root), warnings)
    for w in warnings:
        print(f"  ! {w}")
    asset, val = assets[a.asset], validator()
    prof = man["profiles"][asset["profile"]]
    errs = val.check_sheet(Path(a.mod_root) / asset["path"], asset) if prof["kind"] == "sheet" else val.check_png(path, prof)
    print(f"written {path}" + (f"  INVALID: {'; '.join(errs)}" if errs else "  (valid)"))
    return 1 if errs else 0


# --------------------------------------------------------------------------- selftest

def fake_sheet(sheet: dict, cfg: dict, rng: random.Random, cell_px: int = 600) -> Image.Image:
    """Synthetic generation: random shapes per cell, jittered, on the sheet chroma (or a painting)."""
    w, h = sheet["cols"] * cell_px, sheet["rows"] * cell_px
    bg = pa.hex_rgb(cfg["chromas"][sheet["chroma"]]["hex"]) if sheet["chroma"] else (60, 70, 90)
    img = Image.new("RGB", (w, h), bg)
    d = ImageDraw.Draw(img)
    full = next(f for f in cfg["families"] if f["name"] == sheet["family"]).get("full_bleed")
    for i in range(len(sheet["cells"])):
        cx = (i % sheet["cols"]) * cell_px + cell_px // 2 + rng.randint(-40, 40)
        cy = (i // sheet["cols"]) * cell_px + cell_px // 2 + rng.randint(-40, 40)
        r = cell_px // 2 - 30 if full else rng.randint(cell_px // 4, int(cell_px * 0.37))
        col = (rng.randint(60, 200), rng.randint(40, 120), rng.randint(30, 90))
        d.rectangle((cx - r, cy - r, cx + r, cy + r), fill=col) if full else d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=col)
        d.ellipse((cx - r // 3, cy - r // 3, cx + r // 3, cy + r // 3), fill=(250, 200, 60))
    return img


def cmd_selftest(args) -> int:
    q, cfg = load_json(QUEUE), load_json(FAMILIES)
    rng = random.Random(7)
    tmp = Path(tempfile.mkdtemp(prefix="bd-nano-"))
    try:
        inbox, mod_root = tmp / "inbox", tmp / "mod"
        inbox.mkdir()
        for k, s in enumerate(q["sheets"]):
            # half named Sxx, half loose (mtime order) to exercise the mapping
            name = f"{s['id']}.png" if k % 2 == 0 else f"gemini_{rng.randint(1000, 9999)}_{k:02d}.png"
            p = inbox / name
            fake_sheet(s, cfg, rng).save(p)
            os.utime(p, (1_000_000 + k, 1_000_000 + k))
        rc = process(inbox, mod_root)
        man = manifest()
        for tool in sorted({a["tool"] for a in man["assets"] if a.get("tool")}):  # derived assets (spin_sheet...)
            r = subprocess.run([sys.executable, "-I", str(REPO / tool), "--mod-root", str(mod_root)])
            rc = rc or r.returncode
        val = validator()
        bad = 0
        for a in man["assets"]:
            prof = man["profiles"][a["profile"]]
            if prof["kind"] == "ogg":
                continue
            errs = val.check_sheet(mod_root / a["path"], a) if prof["kind"] == "sheet" else (
                val.check_png(mod_root / a["path"], prof) if (mod_root / a["path"]).exists() else ["missing"])
            if errs:
                bad += 1
                print(f"  selftest FAIL {a['id']}: {errs}")
        print(f"SELFTEST: {'OK' if rc == 0 and bad == 0 else 'FAIL'} ({bad} invalid or missing image assets)")
        return 0 if rc == 0 and bad == 0 else 1
    finally:
        if args.keep:
            print(f"kept {tmp}")
        else:
            shutil.rmtree(tmp, ignore_errors=True)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("build").add_argument("--fresh", action="store_true", help="repack every sheet from S01 (breaks the mapping of images already generated)")
    p = sub.add_parser("process")
    p.add_argument("--sheets", help="comma list, e.g. S01,S04")
    s = sub.add_parser("single")
    s.add_argument("asset"); s.add_argument("image")
    pr = sub.add_parser("prompt")
    pr.add_argument("asset")
    st = sub.add_parser("selftest")
    st.add_argument("--keep", action="store_true", help="keep the temp inbox/mod root for inspection")
    for sp in (p, s):
        sp.add_argument("--inbox", default=os.environ.get("BD_NANO_INBOX", str(REPO / ".dev" / "nano-inbox")))
        sp.add_argument("--mod-root", default=os.environ.get("BD_MOD_ROOT", str(REPO / "mod" / "brood-delve")))
    a = ap.parse_args()
    if a.cmd == "prompt":
        print(single_prompt(a.asset))
        return 0
    return {"build": cmd_build, "process": cmd_process, "single": cmd_single, "selftest": cmd_selftest}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
