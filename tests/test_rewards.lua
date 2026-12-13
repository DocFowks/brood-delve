local T = require("lib.t")
local cfg = require("prototypes.config.materials")
local R = require("scripts.rewards.rules")
local loot = require("prototypes.config.loot")

T.suite("rewards (M7)")

T.it("chitin drops: chance grows with Harvest, counts grow with tier", function()
  local function rate(h)
    local n = 0
    for s = 1, 2000 do if R.chitin(cfg, { seed = s, tier = 1, harvest = h }) > 0 then n = n + 1 end end
    return n / 2000
  end
  local r0, r3 = rate(0), rate(3)
  T.truthy(math.abs(r0 - cfg.drops.chitin.chance) < 0.04, "base " .. r0)
  T.truthy(r3 > r0 * 2, ("harvest %.2f vs %.2f"):format(r3, r0))
  local hi = 0
  for s = 1, 500 do hi = math.max(hi, R.chitin(cfg, { seed = s, tier = 10, harvest = 3 })) end
  T.truthy(hi > cfg.drops.chitin.count[2], "tier scaling " .. hi)
end)

T.it("elite samples: Harvest rank 3 adds one", function()
  local a, b = 0, 0
  for s = 1, 200 do a = a + R.samples(cfg, { seed = s }); b = b + R.samples(cfg, { seed = s, harvest = 3 }) end
  T.eq(b - a, 200)
end)

T.it("schematic pity: guaranteed after `pity` misses, counter resets", function()
  local misses, max_gap, gap = 0, 0, 0
  for s = 1, 500 do
    local got
    got, misses = R.schematic(cfg, s, misses)
    if got then gap = 0 else gap = gap + 1 end
    max_gap = math.max(max_gap, gap)
  end
  T.truthy(max_gap < cfg.schematic.pity, "gap " .. max_gap)
  local got, m = R.schematic(cfg, 1, cfg.schematic.pity - 1)
  T.truthy(got); T.eq(m, 0)
end)

T.it("Insight: capped over a sliding window", function()
  local w, units = {}, cfg.insight.spark_units
  T.eq(R.insight_take(cfg, w, 0, 10, 30), 6)      -- 30 units / 5 = 6 sparks
  T.eq(R.insight_take(cfg, w, 100, 10, 30), 0)    -- cap reached
  T.eq(R.insight_take(cfg, w, cfg.insight.window, 3, 30), 3) -- window slid
  T.eq(#w, 1); T.eq(w[1].units, 3 * units)
  T.eq(R.insight_take(cfg, {}, 0, 5, 0), 0)       -- cap 0 = Insight off
end)

T.it("force bonuses accumulate up to their cap", function()
  local st, b = {}, cfg.force_bonuses.purge[1]
  local total = 0
  for _ = 1, 50 do total = total + R.bonus(st, b) end
  T.truthy(math.abs(total - b.cap) < 1e-9 and math.abs(st[b.key] - b.cap) < 1e-9)
  T.eq(R.bonus(st, b), 0)
end)

T.it("purge evolution drop is capped per hour", function()
  local log = {}
  local a = R.purge_evo(cfg, log, 0, 5)
  T.truthy(math.abs(a - 0.05) < 1e-9)
  local b = R.purge_evo(cfg, log, 10, 8)
  T.truthy(math.abs(a + b - cfg.purge.evo_cap_per_hour) < 1e-9)
  T.eq(R.purge_evo(cfg, log, 20, 8), 0)
  T.truthy(R.purge_evo(cfg, log, cfg.purge.evo_window + 20, 2) > 0)
end)

T.it("link ids: stable, positive, distinct per lair", function()
  local seen = {}
  for id = 1, 300 do
    local l = R.link_id(id)
    T.eq(l, R.link_id(id)); T.truthy(l > 0 and l <= 0x7fffffff)
    T.truthy(not seen[l]); seen[l] = true
  end
end)

T.it("hive ore veins only from their tier, about their share", function()
  T.truthy(not R.hive_ore(cfg, 1, 1, cfg.hive_ore.min_tier - 1))
  local n = 0
  for s = 1, 1000 do if R.hive_ore(cfg, s, 3, 8) then n = n + 1 end end
  T.truthy(math.abs(n / 1000 - cfg.hive_ore.share) < 0.05, "share " .. n)
end)

T.it("loot materials have the cache entry shape", function()
  for _, e in ipairs(cfg.loot) do
    T.truthy(e.item:match("^bd%-") and e.count[1] <= e.count[2] and e.weight > 0 and e.min_tier <= e.max_tier, e.item)
  end
  T.truthy(#loot.entries > 0)
end)
