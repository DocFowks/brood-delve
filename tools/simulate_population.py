"""Offline population statistics on real Lua 5.2 (same code as the game).

Usage: .dev/venv/Scripts/python -I tools/simulate_population.py [--seeds 1000] [--tiers 1,3,5,10]
Checks every plan with Population.validate (budget within tolerance, floor only, empty antechamber).
Reports spawns, elites, caches per dungeon and the slowest plan_room call (planned one room per tick in game).
Exit 0 when 100 % of the plans are valid.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import lupa.lua52 as lua52

ROOT = Path(__file__).resolve().parent.parent
MOD = ROOT / "mod" / "brood-delve"

LUA = r"""
local Generate = require("scripts.dungeon.gen.generate")
local Population = require("scripts.dungeon.gen.population")
local dcfg = require("prototypes.config.dungeon")
local cfg = require("prototypes.config.population")
return function(seed, tier, theme)
  local st = Generate.start({ seed = seed, tier = tier, theme = theme }, dcfg)
  while not Generate.done(st) do Generate.step(st, dcfg) end
  local l = Generate.result(st)
  local ctx = { seed = seed * 31 + 7, tier = tier, theme = theme, cfg = cfg, dcfg = dcfg }
  local plan, worst = {}, 0
  for _, room in ipairs(l.rooms) do
    local t0 = os.clock()
    plan[room.id] = Population.plan_room(l, room, ctx)
    worst = math.max(worst, os.clock() - t0)
  end
  local ok, why = Population.validate(l, plan, ctx)
  local spawns, elites, caches, budget, spent = 0, 0, 0, 0, 0
  for _, p in pairs(plan) do
    spawns, caches = spawns + #p.spawns, caches + #p.caches
    budget, spent = budget + p.budget, spent + p.spent
    for _, s in ipairs(p.spawns) do if s.elite then elites = elites + 1 end end
  end
  return ok, why or "", spawns, elites, caches, budget, spent, worst * 1000
end
"""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", type=int, default=1000)
    ap.add_argument("--tiers", default="1,3,5,10")
    a = ap.parse_args()
    rt = lua52.LuaRuntime(unpack_returned_tuples=True)
    rt.execute(f'package.path = "{(MOD / "?.lua").as_posix()}"')
    sim = rt.execute(LUA)
    themes = ["fungal_warren", "acid_wastes", "chitin_depths", "crashed_hulk", "ember_rift", "flooded_burrows"]
    ok_all = True
    for tier in [int(t) for t in a.tiers.split(",")]:
        valid, bad, sp, el, ca, worst, ratio = 0, [], 0, 0, 0, 0.0, 0.0
        for seed in range(1, a.seeds + 1):
            ok, why, s, e, c, b, spent, w = sim(seed * 7919 + tier, tier, themes[seed % 6])
            if ok:
                valid += 1
            else:
                bad.append((seed, why))
            sp, el, ca, worst = sp + s, el + e, ca + c, max(worst, w)
            ratio += spent / b if b else 1
        n = a.seeds
        print(f"tier {tier:2}: valid {valid}/{n}  spawns/dungeon {sp / n:6.1f}  elites {el / max(1, sp):5.1%}  "
              f"caches/dungeon {ca / n:4.1f}  spent/budget {ratio / n:5.1%}  slowest room plan {worst:5.2f} ms")
        for seed, why in bad[:5]:
            print(f"    seed {seed}: {why}")
        ok_all &= valid == n
    print("RESULT:", "OK" if ok_all else "FAIL")
    return 0 if ok_all else 1


if __name__ == "__main__":
    sys.exit(main())
