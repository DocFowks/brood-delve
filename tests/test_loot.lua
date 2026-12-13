local T = require("lib.t")
local lcfg = require("prototypes.config.loot")
local Loot = require("scripts.loot.roll")

T.suite("loot")

local function total(list) local n = 0 for _, s in ipairs(list) do n = n + s.count end return n end

T.it("deterministic per seed, sorted, merged", function()
  local a = Loot.roll(lcfg, { tier = 4, theme = "acid_wastes", seed = 77 })
  local b = Loot.roll(lcfg, { tier = 4, theme = "acid_wastes", seed = 77 })
  T.deep(a, b)
  for i = 2, #a do T.truthy(a[i - 1].name < a[i].name, "not sorted or not merged") end
  T.truthy(#a >= 1)
end)

T.it("two players get independent rolls", function()
  local same = 0
  for s = 1, 20 do
    local a = Loot.roll(lcfg, { tier = 3, theme = "chitin_depths", seed = Loot.seed(s, "r2c1", 1) })
    local b = Loot.roll(lcfg, { tier = 3, theme = "chitin_depths", seed = Loot.seed(s, "r2c1", 2) })
    local ka, kb = "", ""
    for _, x in ipairs(a) do ka = ka .. x.name .. x.count end
    for _, x in ipairs(b) do kb = kb .. x.name .. x.count end
    if ka == kb then same = same + 1 end
  end
  T.truthy(same <= 2, "rolls too often identical: " .. same)
end)

T.it("respects tiers and themes", function()
  for s = 1, 200 do
    for _, it in ipairs(Loot.roll(lcfg, { tier = 1, theme = "chitin_depths", seed = s })) do
      T.truthy(it.name ~= "processing-unit" and it.name ~= "speed-module", "tier 1 gave " .. it.name)
      T.truthy(it.name ~= "raw-fish" and it.name ~= "repair-pack", "theme filter broken: " .. it.name)
    end
  end
end)

T.it("multiplier, tier scaling and major caches give more", function()
  local base, mult, major, high = 0, 0, 0, 0
  for s = 1, 100 do
    base = base + total(Loot.roll(lcfg, { tier = 3, theme = "ember_rift", seed = s }))
    mult = mult + total(Loot.roll(lcfg, { tier = 3, theme = "ember_rift", seed = s, mult = 2 }))
    major = major + total(Loot.roll(lcfg, { tier = 3, theme = "ember_rift", seed = s, major = true }))
    high = high + total(Loot.roll(lcfg, { tier = 3, theme = "ember_rift", seed = s, mult = 0.01 }))
  end
  T.truthy(mult > base * 1.8, "multiplier")
  T.truthy(major > base * 2, "major")
  T.truthy(high >= 100, "counts never drop below 1")
end)
