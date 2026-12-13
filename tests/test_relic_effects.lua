local T = require("lib.t")
local cfg = require("prototypes.config.relics")
local tcfg = require("prototypes.config.talents")
local Relic = require("scripts.relics.gen")
local Stats = require("scripts.rpg.stats")

T.suite("relic effects")

local function near(a, b) return math.abs(a - b) < 1e-9 end

local function relic(base, affixes, set)
  return { v = 1, base = base, rarity = "rare", ilvl = 1, affixes = affixes, set = set, name = "x", seed = 1, rerolls = 0 }
end

T.it("implicit + affixes become talent-format effects", function()
  local r = relic("sigil", { { id = "ferocity", roll = 0, value = 0.05 }, { id = "reach", roll = 0, value = 2 } })
  local s = Stats.total(tcfg, {}, {}, Relic.effects(cfg, r))
  T.truthy(near(s.dmg.all, 0.04 + 0.05))
  T.eq(s.mods.character_reach_distance_bonus, 2)
  T.eq(s.mods.character_build_distance_bonus, 2)
end)

T.it("talents and relics add up", function()
  local r = relic("charm", { { id = "vitality", roll = 0, value = 30 } })
  local s = Stats.total(tcfg, { grit = 2 }, {}, Relic.effects(cfg, r))
  T.eq(s.mods.character_health_bonus, 80 + 20 + 30)
end)

T.it("set bonuses at 2 and 4 pieces", function()
  local set = "chitin_crown"
  local two = { relic("charm", {}, set), relic("sigil", {}, set) }
  local e2 = Relic.set_effects(cfg, two)
  local s2 = Stats.total(tcfg, {}, {}, e2)
  T.truthy(near(s2.dmg.elite, 0.20)); T.eq(s2.val.damage_reduction, nil)
  local four = { relic("charm", {}, set), relic("sigil", {}, set), relic("totem", {}, set), relic("core", {}, set) }
  local s4 = Stats.total(tcfg, {}, {}, Relic.set_effects(cfg, four))
  T.truthy(near(s4.dmg.elite, 0.20)); T.truthy(near(s4.val.damage_reduction, 0.15))
  T.eq(#Relic.set_effects(cfg, { relic("charm", {}, set) }), 0)
  T.deep(Relic.active_sets(cfg, four), { { id = set, pieces = 4 } })
end)

T.it("malus effects", function()
  local r = relic("charm", {})
  r.rarity, r.malus = "hive_touched", { id = "frailty", roll = 0, value = 0.15 }
  local s = Stats.total(tcfg, {}, {}, Relic.effects(cfg, r))
  T.truthy(near(s.val.damage_taken, 0.15))
end)
