"""Load the mod in the real game, isolated from the user's Factorio profile, and check the log.

Steps: isolated config (.dev/config/config.ini, write-data in .dev/write-data), mod directory
.dev/mods with a junction to mod/brood-delve, `--create` (data stage + on_init), then
`--benchmark` (load path: on_load + ticks). Fails on any error line or missing selftest OK.

Usage: python -I tools/factorio_check.py [--seed N] [--ticks N] [--timeout S]
Config: FACTORIO_PATH from the environment, else from .dev/local.env (KEY=VALUE lines).
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEV = ROOT / ".dev"
MOD_NAME = "brood-delve"
MOD_SRC = ROOT / "mod" / MOD_NAME

ERROR_RE = re.compile(r"\bError\b|\[brood-delve\] ERROR|Failed to load mods|Mod .* failed|stack traceback")
SELFTEST_RE = re.compile(r"\[brood-delve\] INFO selftest OK")


def load_env() -> dict[str, str]:
    env = dict(os.environ)
    local = DEV / "local.env"
    if local.exists():
        for line in local.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                env.setdefault(key.strip(), value.strip())
    return env


def ensure_layout(factorio_path: Path, enable_mod: bool = True) -> tuple[Path, Path]:
    write_data = DEV / "write-data"
    mods = DEV / "mods"
    cfg = DEV / "config" / "config.ini"
    for d in (write_data, mods, cfg.parent, DEV / "saves"):
        d.mkdir(parents=True, exist_ok=True)
    cfg.write_text(
        "[path]\n"
        "read-data=__PATH__executable__/../../data\n"
        f"write-data={write_data.as_posix()}\n",
        encoding="utf-8",
    )
    link = mods / MOD_NAME
    if not link.exists():
        if os.name != "nt":
            link.symlink_to(MOD_SRC, target_is_directory=True)
        else:
            import _winapi
            _winapi.CreateJunction(str(MOD_SRC), str(link))
    (mods / "mod-list.json").write_text(json.dumps({"mods": [
        {"name": "base", "enabled": True},
        {"name": MOD_NAME, "enabled": enable_mod},
    ]}, indent=2), encoding="utf-8")
    exe = factorio_path / "bin" / "x64" / "factorio.exe"
    if not exe.exists():
        sys.exit(f"[factorio_check] executable not found under FACTORIO_PATH: {exe}")
    return exe, cfg


MODS_DIR = None  # --zip: a mods folder holding only the packaged zip


def use_zip(zip_path: Path) -> None:
    """Mods folder with only base and the packaged zip (tools/package_mod.py), for the load check."""
    global MODS_DIR
    import shutil
    MODS_DIR = DEV / "zip-mods"
    if MODS_DIR.exists():
        shutil.rmtree(MODS_DIR)
    MODS_DIR.mkdir(parents=True)
    shutil.copy2(zip_path, MODS_DIR / zip_path.name)
    (MODS_DIR / "mod-list.json").write_text(json.dumps({"mods": [
        {"name": "base", "enabled": True}, {"name": MOD_NAME, "enabled": True}]}, indent=2), encoding="utf-8")


def run(exe: Path, cfg: Path, args: list[str], timeout: int) -> tuple[int, str]:
    cmd = [str(exe), "-c", str(cfg), "--mod-directory", str(MODS_DIR or DEV / "mods"), "--disable-audio", *args]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace",
                              timeout=timeout)
    except subprocess.TimeoutExpired as exc:  # subprocess.run kills the child on timeout
        return -1, (exc.stdout or "") if isinstance(exc.stdout, str) else ""
    return proc.returncode, proc.stdout + proc.stderr


def scan(label: str, output: str) -> tuple[list[str], bool]:
    log_file = DEV / "write-data" / "factorio-current.log"
    text = output + "\n" + (log_file.read_text(encoding="utf-8", errors="replace") if log_file.exists() else "")
    errors = sorted({ln.strip() for ln in text.splitlines() if ERROR_RE.search(ln)})
    mod_lines = [ln.strip() for ln in text.splitlines() if "[brood-delve]" in ln]
    print(f"--- {label}: {len(mod_lines)} mod log line(s)")
    for ln in dict.fromkeys(mod_lines):
        print("   ", ln[-200:])
    return errors, bool(SELFTEST_RE.search(text))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=123456)
    ap.add_argument("--ticks", type=int, default=600)
    ap.add_argument("--timeout", type=int, default=300)
    ap.add_argument("--zip", type=Path, default=None, help="load this packaged zip instead of the source folder")
    args = ap.parse_args()

    env = load_env()
    if not env.get("FACTORIO_PATH"):
        print("[factorio_check] FACTORIO_PATH missing (environment or .dev/local.env)", file=sys.stderr)
        return 2
    exe, cfg = ensure_layout(Path(env["FACTORIO_PATH"]))
    if args.zip:
        use_zip(args.zip.resolve())
        print(f"loading the zip {args.zip.name}")
    save = DEV / "saves" / "check.zip"
    if save.exists():
        save.unlink()

    failed = False
    code, out = run(exe, cfg, ["--create", str(save), "--map-gen-seed", str(args.seed)], args.timeout)
    errors, selftest_ok = scan("create", out)
    print(f"create: exit={code} save={'yes' if save.exists() else 'NO'} selftest={'OK' if selftest_ok else 'MISSING'}")
    if code != 0 or not save.exists() or not selftest_ok or errors:
        failed = True
    for e in errors:
        print("  ERROR:", e[-300:])

    if save.exists():
        code, out = run(exe, cfg, ["--benchmark", str(save), "--benchmark-ticks", str(args.ticks),
                                   "--benchmark-sanitize"], args.timeout)
        errors, _ = scan("benchmark", out)
        perf = [ln.strip() for ln in out.splitlines() if "ms" in ln and ("avg" in ln or "Performed" in ln)]
        print(f"benchmark: exit={code} {' | '.join(perf[-2:])}")
        if code != 0 or errors:
            failed = True
        for e in errors:
            print("  ERROR:", e[-300:])

    print("\nRESULT:", "FAIL" if failed else "OK")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
