"""Builds dist/brood-delve-installer.zip: the mod zip dist/brood-delve_<version>.zip (made first by
tools/package_mod.py) plus installer/install-brood-delve.bat (CRLF) and a short LISEZMOI.txt.

The installer name has no version on purpose: the website links to
releases/latest/download/brood-delve-installer.zip, which then always serves the newest release.

Usage: python tools/build_installer.py   (stdlib only; same call locally and in CI)."""
import json
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MOD = ROOT / "mod" / "brood-delve"
DIST = ROOT / "dist"
BAT = ROOT / "installer" / "install-brood-delve.bat"
INSTALLER_NAME = "brood-delve-installer.zip"

README = """Brood Delve {version} - installeur pour Factorio (version Steam, Windows)

1. Extraire tout ce zip dans un dossier (clic droit > Extraire tout).
2. Quitter Factorio.
3. Double-cliquer sur install-brood-delve.bat.

Le .bat trouve Factorio via Steam, copie {mod_zip} dans le dossier mods
(%APPDATA%\\Factorio\\mods), retire les anciennes versions de Brood Delve et active le mod.

Installation manuelle (autre version de Factorio) : copier {mod_zip} dans le dossier mods,
puis activer Brood Delve dans Menu > Mods.
"""


def main() -> int:
    version = json.loads((MOD / "info.json").read_text(encoding="utf-8"))["version"]
    mod_zip = DIST / f"brood-delve_{version}.zip"
    if not mod_zip.is_file():
        print(f"FAIL {mod_zip.relative_to(ROOT)} missing: run tools/package_mod.py first")
        return 1
    bat = BAT.read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
    out = DIST / INSTALLER_NAME
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.write(mod_zip, mod_zip.name, compress_type=zipfile.ZIP_STORED)  # already compressed
        z.writestr(BAT.name, bat)
        z.writestr("LISEZMOI.txt", README.format(version=version, mod_zip=mod_zip.name).replace("\n", "\r\n"))
    with zipfile.ZipFile(out) as z:
        names = sorted(z.namelist())
        bad = z.testzip()
    expected = sorted([mod_zip.name, BAT.name, "LISEZMOI.txt"])
    if bad or names != expected:
        print(f"FAIL installer content {names} (bad={bad})")
        return 1
    print(f"OK {out.relative_to(ROOT)}: {', '.join(names)}, {out.stat().st_size / 1e6:.2f} MB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
