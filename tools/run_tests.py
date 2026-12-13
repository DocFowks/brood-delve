"""Run the pure-Lua test suite on a real Lua 5.2 runtime (Factorio uses Lua 5.2.1).

Usage: python -I tools/run_tests.py [filter]
Requires the project venv: python -m venv .dev/venv && .dev/venv/Scripts/python -m pip install lupa pillow
"""
from __future__ import annotations

import sys
from pathlib import Path

try:
    import lupa.lua52 as lua52
except ImportError:
    sys.exit("[run_tests] lupa missing: .dev/venv/Scripts/python -m pip install lupa")

ROOT = Path(__file__).resolve().parent.parent
MOD = ROOT / "mod" / "brood-delve"
TESTS = ROOT / "tests"


def main() -> int:
    rt = lua52.LuaRuntime(unpack_returned_tuples=True)
    lua_path = ";".join(str(p / "?.lua").replace("\\", "/") for p in (MOD, TESTS))
    rt.execute(f'package.path = "{lua_path}"')
    if rt.eval("_VERSION") != "Lua 5.2":
        print("[run_tests] unexpected Lua version", rt.eval("_VERSION"))
        return 2
    rt.globals().TEST_FILTER = sys.argv[1] if len(sys.argv) > 1 else None
    run_all = str(TESTS / "run_all.lua").replace("\\", "/")
    passed, failed, failures = rt.execute(f'return dofile("{run_all}")')
    if failures:
        print(failures)
    print(f"\n{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
