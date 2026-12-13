local T = require("lib.t")
local cfg = require("prototypes.config.relics")
local Relic = require("scripts.relics.gen")

T.suite("relics")

local KIND = {}
for _, a in ipairs(cfg.affixes) do KIND[a.id] = a end

T.it("same seed, same relic; tags are plain data", function()
  local a = Relic.roll(cfg, { seed = 1234, tier = 5 })
  local b = Relic.roll(cfg, { seed = 1234, tier = 5 })
  T.deep(a, b)
  T.eq(a.v, cfg.schema)
  T.truthy(type(a.name) == "string" and #a.name > 2)
  T.truthy(not T.deep_eq(a, Relic.roll(cfg, { seed = 1235, tier = 5 })))
end)

T.it("affix count, no duplicates, prefix/suffix balance, values in range", function()
  for seed = 1, 3000 do
    local r = Relic.roll(cfg, { seed = seed, tier = 1 + seed % 10 })
    local rar = Relic.rarity(cfg, r.rarity)
    T.eq(#r.affixes, rar.affixes)
    local seen, pre, suf = {}, 0, 0
    local half = math.ceil(rar.affixes / 2)
    local scale = Relic.scale(cfg, r.ilvl) * (rar.mult or 1)
    for _, a in ipairs(r.affixes) do
      T.truthy(not seen[a.id], "duplicate " .. a.id); seen[a.id] = true
      local def = KIND[a.id]
      if def.kind == "prefix" then pre = pre + 1 else suf = suf + 1 end
      if def.int then
        T.truthy(a.value >= 1 and a.value == math.floor(a.value), a.id .. " int " .. a.value)
      else
        T.truthy(a.value >= def.min * scale - 1e-4 and a.value <= def.max * scale + 1e-4, a.id .. " " .. a.value)
      end
    end
    T.truthy(pre <= half and suf <= half, "balance " .. pre .. "/" .. suf)
    T.eq(r.malus ~= nil, rar.malus == true)
    if r.set then T.truthy(rar.set_chance, "set on " .. r.rarity) end
  end
end)

T.it("forced base and rarity", function()
  local r = Relic.roll(cfg, { seed = 9, tier = 3, base = "totem", rarity = "legendary" })
  T.eq(r.base, "totem"); T.eq(r.rarity, "legendary"); T.eq(#r.affixes, 5)
end)

T.it("rarity distribution follows the weights (10 000 rolls per tier)", function()
  for _, tier in ipairs({ 1, 10 }) do
    local n, count = 10000, {}
    for s = 1, n do
      local r = Relic.roll(cfg, { seed = s * 7919 + tier, tier = tier })
      count[r.rarity] = (count[r.rarity] or 0) + 1
    end
    local total = 0
    for _, r in ipairs(cfg.rarities) do total = total + (tier == 1 and r.w1 or r.w10) end
    for _, r in ipairs(cfg.rarities) do
      local want = (tier == 1 and r.w1 or r.w10) / total * 100
      local got = (count[r.id] or 0) / n * 100
      T.truthy(math.abs(got - want) <= 2, r.id .. " tier " .. tier .. ": " .. got .. " vs " .. want)
    end
  end
end)

T.it("cache and elite drops: chance, determinism", function()
  local got = 0
  for s = 1, 2000 do if Relic.drop(cfg, { seed = s, tier = 4, chance = cfg.drops.generic_cache }) then got = got + 1 end end
  T.truthy(math.abs(got / 2000 - 0.2) < 0.03, "generic " .. got)
  T.truthy(Relic.drop(cfg, { seed = 5, tier = 4, chance = cfg.drops.major_cache }))
  T.deep(Relic.drop(cfg, { seed = 5, tier = 4, chance = 1 }), Relic.drop(cfg, { seed = 5, tier = 4, chance = 1 }))
  T.eq(Relic.drop(cfg, { seed = 5, tier = 4, chance = 0 }), nil)
end)
