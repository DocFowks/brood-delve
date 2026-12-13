local T = require("lib.t")
local cfg = require("prototypes.config.relics")
local Relic = require("scripts.relics.gen")

T.suite("relic forge")

local KIND = {}
for _, a in ipairs(cfg.affixes) do KIND[a.id] = a.kind end

T.it("reroll changes exactly one affix, same kind, no duplicate", function()
  for seed = 1, 400 do
    local r = Relic.roll(cfg, { seed = seed, tier = 6, rarity = "legendary" })
    local i = 1 + seed % #r.affixes
    local n = Relic.reroll(cfg, r, i, seed * 31)
    T.eq(#n.affixes, #r.affixes)
    T.eq(n.rerolls, r.rerolls + 1)
    local changed, seen = 0, {}
    for k, a in ipairs(n.affixes) do
      T.truthy(not seen[a.id]); seen[a.id] = true
      if k == i then
        T.truthy(a.id ~= r.affixes[k].id, "affix changed")
        T.eq(KIND[a.id], KIND[r.affixes[k].id])
      else
        T.deep(a, r.affixes[k])
      end
      if not T.deep_eq(a, r.affixes[k]) then changed = changed + 1 end
    end
    T.eq(changed, 1)
    T.eq(r.rerolls, 0, "original untouched")
  end
end)

T.it("costs and salvage value", function()
  local r = Relic.roll(cfg, { seed = 3, tier = 1, rarity = "rare" })
  T.eq(Relic.salvage_value(cfg, r), 4)
  T.eq(Relic.reroll_cost(cfg, r), 3)
  local r2 = Relic.reroll(cfg, r, 1, 77)
  T.eq(Relic.reroll_cost(cfg, r2), 6)
  local r3 = Relic.reroll(cfg, r2, 2, 78)
  T.eq(Relic.reroll_cost(cfg, r3), 12)
  local hi = Relic.roll(cfg, { seed = 3, tier = 6, rarity = "legendary" })
  T.eq(Relic.salvage_value(cfg, hi), math.floor(16 * (1 + 0.2 * 5)))
end)
