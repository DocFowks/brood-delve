"""Offline dungeon generation statistics on real Lua 5.2 (same code as the game).

Usage: .dev/venv/Scripts/python -I tools/simulate_dungeons.py [--seeds 1000] [--tiers 1,3,5,10] [--json out.json]
Checks: every result passes Validate.result; reports fallback rate, attempts, rooms, tiles, steps,
total and per-step generation time (max step time is the in-game per-tick worry).
M6a: one seed in four is generated with the wide_tunnels corridors; every layout gets its room archetypes
(run seed) and lair affixes, checked by Archetypes.validate; the features of every room are computed
(worst time per room = one in-game tick) and the archetype / affix mix is reported per tier.
Exit 0 when 100 % valid, fallback <= 1 %, every archetype valid and drawn, for every tier.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import lupa.lua52 as lua52

ROOT = Path(__file__).resolve().parent.parent
MOD = ROOT / "mod" / "brood-delve"

LUA = r"""
local Generate = require("scripts.dungeon.gen.generate")
local Validate = require("scripts.dungeon.gen.validate")
local cfg = require("prototypes.config.dungeon")
local rcfg = require("prototypes.config.rooms")
local lcfg = require("prototypes.config.lair_affixes")
local A = require("scripts.dungeon.gen.archetypes")
local LA = require("scripts.dungeon.gen.lair_affixes")
return function(seed, tier, theme, wide)
  local params = { seed = seed, tier = tier, theme = theme }
  if wide then params.corridor = { width_min = 6, width_max = 8 } end
  local st = Generate.start(params, cfg)
  local steps, max_step, total = 0, 0, 0
  while not Generate.done(st) do
    local t0 = os.clock()
    Generate.step(st, cfg)
    local dt = os.clock() - t0
    steps, total = steps + 1, total + dt
    if dt > max_step then max_step = dt end
  end
  local r = Generate.result(st)
  local ok, why = Validate.result(r, cfg)
  -- M6a: archetypes and affixes of a run, then every room's features
  local affixes = LA.roll(lcfg, { seed = seed * 31 + 7, tier = tier })
  local p = { seed = seed * 17 + 3, tier = tier, theme = theme, affixes = LA.set(affixes) }
  local map = A.assign(r, p, rcfg)
  local aok, awhy = A.validate(r, map, p, rcfg)
  local counts, fmax = {}, 0
  for _, room in ipairs(r.rooms) do
    counts[#counts + 1] = map[room.id]
    local t0 = os.clock()
    A.features(r, room, map[room.id], p, rcfg, lcfg)
    fmax = math.max(fmax, os.clock() - t0)
  end
  return ok, why or "", r.fallback, r.attempts, #r.rooms, r.floor_count, r.band_count, r.rock_count,
         r.grid_w, r.grid_h, steps, total * 1000, max_step * 1000, Generate.digest(r), r.lock ~= nil,
         aok, awhy or "", table.concat(counts, ","), table.concat(affixes, ","), fmax * 1000
end
"""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", type=int, default=1000)
    ap.add_argument("--tiers", default="1,3,5,10")
    ap.add_argument("--json")
    a = ap.parse_args()
    rt = lua52.LuaRuntime(unpack_returned_tuples=True)
    rt.execute(f'package.path = "{(MOD / "?.lua").as_posix()}"')
    gen = rt.execute(LUA)
    themes = ["fungal_warren", "acid_wastes", "chitin_depths", "crashed_hulk", "ember_rift", "flooded_burrows"]
    report, ok_all = {}, True
    for tier in [int(t) for t in a.tiers.split(",")]:
        st = {"valid": 0, "invalid": [], "fallback": 0, "attempts": [], "rooms": [], "floor": [], "steps": [],
              "ms": [], "max_step_ms": 0.0, "grid": 0, "locked": 0, "digests": set(),
              "arch_bad": [], "arch": {}, "affix": {}, "feat_ms": 0.0, "arch_rooms": 0}
        for seed in range(1, a.seeds + 1):
            theme = themes[seed % 6]
            (ok, why, fb, att, rooms, floor, band, rocks, gw, gh, steps, ms, mstep, dig, locked,
             aok, awhy, arch, aff, fms) = gen(seed * 7919 + tier, tier, theme, seed % 4 == 0)
            if not aok:
                st["arch_bad"].append((seed, awhy))
            for x in arch.split(","):
                st["arch"][x] = st["arch"].get(x, 0) + 1
                st["arch_rooms"] += 1
                if x == "acid_lake" and theme == "flooded_burrows":
                    st["arch_bad"].append((seed, "acid lake in flooded burrows"))
            for x in filter(None, aff.split(",")):
                st["affix"][x] = st["affix"].get(x, 0) + 1
            st["feat_ms"] = max(st["feat_ms"], fms)
            if ok:
                st["valid"] += 1
            else:
                st["invalid"].append((seed, why))
            st["fallback"] += 1 if fb else 0
            st["locked"] += 1 if locked else 0
            st["attempts"].append(att); st["rooms"].append(rooms); st["floor"].append(floor)
            st["steps"].append(steps); st["ms"].append(ms)
            st["max_step_ms"] = max(st["max_step_ms"], mstep)
            st["grid"] = max(st["grid"], gw, gh)
            st["digests"].add(dig)
        n = a.seeds
        fb_rate = st["fallback"] / n
        row = {
            "valid_pct": 100.0 * st["valid"] / n, "fallback_pct": 100.0 * fb_rate,
            "locked_pct": 100.0 * st["locked"] / n, "distinct_layouts": len(st["digests"]),
            "attempts_avg": sum(st["attempts"]) / n, "rooms_min": min(st["rooms"]), "rooms_avg": sum(st["rooms"]) / n,
            "rooms_max": max(st["rooms"]), "floor_avg": sum(st["floor"]) // n, "floor_max": max(st["floor"]),
            "grid_max_cells": st["grid"], "steps_avg": sum(st["steps"]) / n, "steps_max": max(st["steps"]),
            "gen_ms_avg": sum(st["ms"]) / n, "gen_ms_max": max(st["ms"]), "step_ms_max": st["max_step_ms"],
            "invalid": st["invalid"][:5],
        }
        report[tier] = row
        rooms_cfg = (MOD / "prototypes" / "config" / "rooms.lua").read_text(encoding="utf-8")
        import re as _re
        body = rooms_cfg[rooms_cfg.index("archetypes = {"):rooms_cfg.index("-- Archetype weight")]
        expected = set()
        for line in body.splitlines():
            m = _re.match(r"^    (\w+) = \{", line)
            mt = _re.search(r"min_tier = (\d+)", line)
            if m and tier >= int(mt.group(1) if mt else 1):
                expected.add(m.group(1))
        missing = sorted(expected - set(st["arch"]))
        row["archetypes"] = {k: round(100.0 * v / st["arch_rooms"], 1) for k, v in sorted(st["arch"].items(), key=lambda kv: -kv[1])}
        row["affixes"] = dict(sorted(st["affix"].items(), key=lambda kv: -kv[1]))
        row["features_ms_max"] = st["feat_ms"]
        ok_tier = st["valid"] == n and fb_rate <= 0.01 and not st["arch_bad"] and not missing
        ok_all &= ok_tier
        print(f"tier {tier:>2}: valid {row['valid_pct']:.1f}% fallback {row['fallback_pct']:.2f}% "
              f"locked {row['locked_pct']:.0f}% distinct {row['distinct_layouts']} | rooms {row['rooms_min']}-"
              f"{row['rooms_max']} (avg {row['rooms_avg']:.1f}) floor avg {row['floor_avg']} max {row['floor_max']} "
              f"grid<={row['grid_max_cells']} | steps avg {row['steps_avg']:.0f} | gen avg {row['gen_ms_avg']:.1f} ms "
              f"max {row['gen_ms_max']:.1f} ms, worst step {row['step_ms_max']:.2f} ms  {'OK' if ok_tier else 'FAIL'}")
        for s, why in row["invalid"]:
            print(f"    invalid seed {s}: {why}")
        print(f"         archetypes (% of rooms): {row['archetypes']}")
        print(f"         lair affixes (runs): {row['affixes']} | worst features {row['features_ms_max']:.2f} ms/room"
              + (f" | MISSING {missing}" if missing else "") + (f" | INVALID {st['arch_bad'][:3]}" if st["arch_bad"] else ""))
    if a.json:
        Path(a.json).write_text(json.dumps(report, indent=1), encoding="utf-8")
    print("RESULT:", "OK" if ok_all else "FAIL")
    return 0 if ok_all else 1


if __name__ == "__main__":
    sys.exit(main())
