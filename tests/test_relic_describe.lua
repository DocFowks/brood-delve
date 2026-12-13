local T = require("lib.t")
local cfg = require("prototypes.config.relics")
local Relic = require("scripts.relics.gen")

T.suite("relic describe")

local function check(ls, depth)
  T.truthy(depth <= 20, "depth")
  if type(ls) ~= "table" then return end
  T.truthy(#ls - 1 <= 20, "params " .. (#ls - 1))
  for i = 2, #ls do check(ls[i], depth + 1) end
end

local function keys(ls, out)
  if type(ls) == "table" then
    if type(ls[1]) == "string" and ls[1] ~= "" then out[ls[1]] = true end
    for i = 2, #ls do keys(ls[i], out) end
  end
  return out
end

T.it("localised string within limits, one key per affix, set and malus lines", function()
  for seed = 1, 300 do
    local r = Relic.roll(cfg, { seed = seed, tier = 10, rarity = seed % 2 == 0 and "hive_touched" or "legendary" })
    local d = Relic.describe(cfg, r)
    check(d, 1)
    local k = keys(d, {})
    T.truthy(k["bd-rarity." .. r.rarity])
    T.truthy(k["bd-relic-base." .. r.base])
    T.truthy(k["bd-relic-implicit." .. r.base])
    for _, a in ipairs(r.affixes) do T.truthy(k["bd-affix." .. a.id], a.id) end
    if r.malus then T.truthy(k["bd-affix." .. r.malus.id]) end
    if r.set then T.truthy(k["bd-set.name-" .. r.set] and k["bd-set.bonus2-" .. r.set] and k["bd-set.bonus4-" .. r.set]) end
    T.truthy(k["bd-relic.salvage"])
  end
end)
