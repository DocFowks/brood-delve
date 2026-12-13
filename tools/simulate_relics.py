"""Offline relic statistics on real Lua 5.2 (same code as the game).

Usage: .dev/venv/Scripts/python -I tools/simulate_relics.py [--n 10000] [--tiers 1,3,5,8,10]
Per tier: rarity shares against the configured weights, set share on epic+, mean affix count, mean
salvage value, and mean drops per dungeon (caches and elites from the drop chances). Then the dust
economy: rerolls one salvage pays for. Exit 0 when every rarity share is within 1.5 points of its weight.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import lupa.lua52 as lua52

ROOT = Path(__file__).resolve().parent.parent
MOD = ROOT / "mod" / "brood-delve"

LUA = r"""
local cfg = require("prototypes.config.relics")
local Relic = require("scripts.relics.gen")
return {
  cfg = cfg,
  roll = function(seed, tier)
    local r = Relic.roll(cfg, { seed = seed, tier = tier })
    return r.rarity, #r.affixes, r.set ~= nil, Relic.salvage_value(cfg, r), Relic.reroll_cost(cfg, r)
  end,
  drop = function(seed, tier, chance) return Relic.drop(cfg, { seed = seed, tier = tier, chance = chance }) ~= nil end,
}
"""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--n", type=int, default=10000)
    ap.add_argument("--tiers", default="1,3,5,8,10")
    ap.add_argument("--caches", type=float, default=4.0, help="caches per dungeon (1 major)")
    ap.add_argument("--elites", type=float, default=30.0, help="elites per dungeon")
    args = ap.parse_args()
    rt = lua52.LuaRuntime(unpack_returned_tuples=True)
    rt.execute(f'package.path = "{(MOD / "?.lua").as_posix()}"')
    api = rt.execute(LUA)
    cfg = api["cfg"]
    rarities = [cfg["rarities"][i] for i in range(1, len(cfg["rarities"]) + 1)]
    drops = cfg["drops"]
    ok = True
    for tier in (int(t) for t in args.tiers.split(",")):
        count, sets, epic_plus, affixes, salvage, cost = {}, 0, 0, 0, 0, 0
        for s in range(args.n):
            rar, n, has_set, sv, rc = api["roll"](s * 7919 + tier, tier)
            count[rar] = count.get(rar, 0) + 1
            affixes += n
            salvage += sv
            cost += rc
            if rar in ("epic", "legendary", "hive_touched"):
                epic_plus += 1
                sets += has_set
        t = (tier - 1) / 9
        weights = {r["id"]: r["w1"] + (r["w10"] - r["w1"]) * t for r in rarities}
        total = sum(weights.values())
        parts = []
        for r in rarities:
            got = count.get(r["id"], 0) / args.n * 100
            want = weights[r["id"]] / total * 100
            ok &= abs(got - want) <= 1.5
            parts.append(f"{r['id']} {got:4.1f}% ({want:4.1f})")
        per_dungeon = (drops["major_cache"] + (args.caches - 1) * drops["generic_cache"] + args.elites * drops["elite"])
        print(f"T{tier:<2} " + " | ".join(parts))
        print(f"    affixes {affixes / args.n:.2f}, set on epic+ {sets / max(1, epic_plus) * 100:.0f}%, "
              f"salvage {salvage / args.n:.1f} dust, first reroll {cost / args.n:.1f} dust "
              f"(one salvage pays {salvage / max(1, cost):.1f} first rerolls), relics per dungeon ~{per_dungeon:.1f}")
    got = sum(1 for s in range(args.n) if api["drop"](s, 4, drops["elite"]))
    print(f"elite drop {got / args.n * 100:.1f}% (config {drops['elite'] * 100:.0f}%)")
    print("RESULT:", "OK" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
