"""Builds the showcase site: copies site/ to an output folder and fills the {{REPO}} and {{VERSION}} placeholders.

The download button points to releases/latest/download/brood-delve-installer.zip, so it follows every new
release by itself; the version shown is the one of the latest release, given at build time.

Usage: python tools/build_site.py [--repo OWNER/NAME] [--version X.Y.Z] [--out DIR]
  --repo    default: $GITHUB_REPOSITORY (set in GitHub Actions)
  --version default: $BD_VERSION, else info.json of the mod
  --out     default: _site"""
import argparse
import json
import os
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", ""))
    ap.add_argument("--version", default=os.environ.get("BD_VERSION", ""))
    ap.add_argument("--out", default=str(ROOT / "_site"))
    args = ap.parse_args()
    if not re.fullmatch(r"[\w.-]+/[\w.-]+", args.repo):
        print(f"FAIL --repo OWNER/NAME required (got {args.repo!r}); GITHUB_REPOSITORY is set in Actions")
        return 1
    version = args.version.lstrip("v") or json.loads(
        (ROOT / "mod" / "brood-delve" / "info.json").read_text(encoding="utf-8"))["version"]
    out = Path(args.out)
    if out.exists():
        shutil.rmtree(out)
    shutil.copytree(SITE, out)
    for page in out.rglob("*.html"):
        text = page.read_text(encoding="utf-8").replace("{{REPO}}", args.repo).replace("{{VERSION}}", version)
        left = re.findall(r"\{\{\w+\}\}", text)
        if left:
            print(f"FAIL unfilled placeholders in {page.name}: {sorted(set(left))}")
            return 1
        page.write_text(text, encoding="utf-8")
    (out / ".nojekyll").write_text("", encoding="utf-8")
    print(f"OK site built in {out} (repo {args.repo}, version {version})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
