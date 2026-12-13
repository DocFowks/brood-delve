local T = require("lib.t")
local cfg = require("prototypes.config.talents")
local rcfg = require("prototypes.config.rpg")
local Talents = require("scripts.rpg.talents")
local Stats = require("scripts.rpg.stats")
local Rng = require("scripts.core.rng")

T.suite("stats")

local function near(a, b) return math.abs(a - b) < 1e-9 end

T.it("sums ranks, keystones and conditions", function()
  local t = { grit = 3, fleetfoot = 2, adrenaline = 2, glass_cannon = 1, firepower = 5, pheromone_mask = 2 }
  local s = Stats.total(cfg, t, {})
  T.truthy(near(s.mods.character_health_bonus, 3 * 40))
  T.truthy(near(s.val.damage_taken, 0.3))
  T.truthy(near(s.mods.character_running_speed_modifier, 0.1), "adrenaline off at full health")
  T.truthy(near(s.dmg.all, 5 * 0.08 + 0.4))
  T.eq(s.val.mask_ticks, 1200)
  T.eq(s.val.mask_cooldown, 4500)
  local low = Stats.total(cfg, t, { low_health = true })
  T.truthy(near(low.mods.character_running_speed_modifier, 0.1 + 0.2))
  T.truthy(Stats.total(cfg, { cartographer = 1 }, {}).flags.reveal)
end)

T.it("apply: values never go below their minimum, and the clamp does not drift", function()
  local c = { character_inventory_slots_bonus = 0, character_running_speed_modifier = 0 }
  for _, m in ipairs(Stats.MODIFIERS) do c[m] = c[m] or 0 end
  local applied = Stats.apply(c, {}, { character_inventory_slots_bonus = -5, character_running_speed_modifier = -1.5 })
  T.eq(c.character_inventory_slots_bonus, 0)
  T.eq(c.character_running_speed_modifier, -1)
  c.character_inventory_slots_bonus = c.character_inventory_slots_bonus + 7 -- another mod adds 7
  applied = Stats.apply(c, applied, {})
  T.eq(c.character_inventory_slots_bonus, 7)
  T.eq(c.character_running_speed_modifier, 0)
  T.eq(next(applied), nil)
end)

T.it("apply: no drift over 100 random respecs, respawns, ranks and foreign changes", function()
  local rng = Rng.new(42)
  local ids = { "grit", "fleetfoot", "long_arm", "field_forge", "scavenger", "deep_pockets", "juggernaut" }
  local control, applied, foreign = {}, {}, {}
  local prof = { level = 60, xp = 0, talents = {} }
  local function fresh()
    control = {}
    for _, m in ipairs(Stats.MODIFIERS) do control[m] = 0 end
    applied = {}
    for m, v in pairs(foreign) do control[m] = v end
  end
  fresh()
  for _ = 1, 100 do
    local r = rng:int(1, 4)
    if r == 1 then Talents.respec(prof)
    elseif r == 2 then fresh() -- respawn: new character, modifiers reset, the other mod sets its part again
    elseif r == 3 then Talents.rank_up(cfg, rcfg, prof, ids[rng:int(1, #ids)])
    else
      local m = Stats.MODIFIERS[rng:int(1, #Stats.MODIFIERS)]
      local d = rng:int(0, 3) -- another mod adds its share (uint32 values cannot go negative)
      foreign[m] = (foreign[m] or 0) + d
      control[m] = control[m] + d
    end
    local target = Stats.total(cfg, prof.talents, {}).mods
    applied = Stats.apply(control, applied, target)
    for _, m in ipairs(Stats.MODIFIERS) do
      T.truthy(near(control[m], (foreign[m] or 0) + (target[m] or 0)), "drift on " .. m)
    end
  end
end)
