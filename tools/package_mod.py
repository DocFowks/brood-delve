"""Builds dist/brood-delve_<version>.zip from mod/brood-delve (folder brood-delve_<version>/ inside, as Factorio
expects), then checks it: info.json version matches the name, the changelog has that version first, no stray
files (dev, tests, caches), every require() target is in the zip.

Usage: python tools/package_mod.py [--exclude GLOB ...]   (globs relative to mod/brood-delve, e.g. graphics/entity/skins/**:
assets delivered ahead of the code that uses them)."""
import argparse
import json
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MOD = ROOT / "mod" / "brood-delve"
DIST = ROOT / "dist"
SKIP_DIRS = {"__pycache__", ".git", ".dev"}
SKIP_SUFFIX = {".pyc", ".psd", ".kra", ".xcf", ".bak", ".tmp"}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--exclude", action="append", default=[], help="glob relative to the mod folder (repeatable)")
    args = ap.parse_args()
    info = json.loads((MOD / "info.json").read_text(encoding="utf-8"))
    version = info["version"]
    first = re.search(r"^Version: (\S+)", (MOD / "changelog.txt").read_text(encoding="utf-8"), re.M)
    if not first or first.group(1) != version:
        print(f"FAIL changelog first version {first and first.group(1)} != info.json {version}")
        return 1
    files = [p for p in sorted(MOD.rglob("*")) if p.is_file()
             and not (set(p.relative_to(MOD).parts) & SKIP_DIRS) and p.suffix.lower() not in SKIP_SUFFIX
             and not any(p.relative_to(MOD).match(g) or p.relative_to(MOD).as_posix().startswith(g.rstrip("*/") + "/")
                         for g in args.exclude)]
    lua_modules = {p.relative_to(MOD).with_suffix("").as_posix().replace("/", ".") for p in files if p.suffix == ".lua"}
    missing = set()
    for p in files:
        if p.suffix == ".lua":
            for m in re.findall(r'require\("([^"]+)"\)', p.read_text(encoding="utf-8")):
                if not m.startswith("__") and m not in lua_modules:
                    missing.add(f"{p.relative_to(MOD).as_posix()} -> {m}")
    if missing:
        print("FAIL missing modules: " + ", ".join(sorted(missing)))
        return 1
    DIST.mkdir(exist_ok=True)
    out = DIST / f"brood-delve_{version}.zip"
    top = f"brood-delve_{version}"
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for p in files:
            z.write(p, f"{top}/{p.relative_to(MOD).as_posix()}")
    with zipfile.ZipFile(out) as z:
        bad = z.testzip()
        names = z.namelist()
    if bad or f"{top}/info.json" not in names:
        print(f"FAIL zip check ({bad})")
        return 1
    print(f"OK {out.relative_to(ROOT)}: {len(names)} files, {out.stat().st_size / 1e6:.2f} MB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
