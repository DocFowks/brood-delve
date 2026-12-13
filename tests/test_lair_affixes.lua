local T = require("lib.t")
local cfg = require("prototypes.config.lair_affixes")
local LA = require("scripts.dungeon.gen.lair_affixes")

T.suite("lair affixes")

T.it("count follows the tier", function()
  T.eq(LA.count(cfg, 1), 0)
  T.eq(LA.count(cfg, 3), 1)
  T.eq(LA.count(cfg, 9), 3)
  T.eq(LA.count(cfg, 30), cfg.count.max)
end)

T.it("draws: distinct, min tier, incompatibilities, deterministic", function()
  local seen = {}
  for seed = 1, 3000 do
    local tier = 1 + seed % 12
    local list = LA.roll(cfg, { seed = seed, tier = tier })
    T.deep(list, LA.roll(cfg, { seed = seed, tier = tier }))
    T.eq(#list, LA.count(cfg, tier))
    local set = {}
    for _, id in ipairs(list) do
      local a = cfg.affixes[id]
      T.truthy(a, id)
      T.truthy(not set[id], "duplicate " .. id)
      T.truthy(tier >= a.min_tier, id .. " min tier")
      set[id] = true
      seen[id] = true
    end
    for _, id in ipairs(list) do
      for other in pairs(cfg.affixes[id].incompatible_with or {}) do T.truthy(not set[other], id .. " + " .. other) end
    end
  end
  for id in pairs(cfg.affixes) do T.truthy(seen[id], "never drawn: " .. id) end
end)

T.it("forced list and an extra positive affix (Deep Delver)", function()
  T.deep(LA.roll(cfg, { seed = 1, tier = 1, force = { "darkness", "flooded" } }), { "darkness", "flooded" })
  for seed = 1, 200 do
    local base = LA.roll(cfg, { seed = seed, tier = 6 })
    local more = LA.roll(cfg, { seed = seed, tier = 6, positive = 1 })
    T.eq(#more, #base + 1)
    local pos = 0
    for _, id in ipairs(more) do if cfg.affixes[id].positive then pos = pos + 1 end end
    T.truthy(pos >= 1)
  end
end)

T.it("reward and xp multipliers multiply", function()
  local r, x = LA.mults(cfg, { "collapsing", "no_construction" })
  T.truthy(math.abs(r - 1.3 * 1.1) < 1e-9)
  T.truthy(math.abs(x - 1.1 * 1.5) < 1e-9)
  local r0, x0 = LA.mults(cfg, {})
  T.eq(r0, 1); T.eq(x0, 1)
end)
