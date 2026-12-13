-- Applies the profile's stats to the player's character (drift free, see Stats.apply) and sizes the
-- satchel. The applied modifiers are tracked per character: a new character starts from zero.
local tcfg = require("prototypes.config.talents")
local rcfg = require("prototypes.config.rpg")
local pcfg = require("prototypes.config.population")
local Stats = require("scripts.rpg.stats")
local Profile = require("scripts.rpg.profile")
local Satchel = require("scripts.dungeon.satchel")
local Where = require("scripts.rpg.where")
local Equip = require("scripts.relics.equip")
local boons_cfg = require("prototypes.config.boons")
local Boons = require("scripts.dungeon.gen.boons")
local mut_cfg = require("prototypes.config.mutagens")
local MUT = {}
for _, m in ipairs(mut_cfg.list) do MUT[m.id] = m end

local Apply = {}

--- Effects on top of the talents: equipped relics and the shrine boons of the current run
--- (p.boons = { [instance id] = { boon ids } }, cleared when the player leaves the dungeon or dies).
function Apply.extra(p)
  local out = Equip.effects(p)
  for _, ids in pairs(p.boons or {}) do
    for _, e in ipairs(Boons.effects(boons_cfg, ids)) do out[#out + 1] = e end
  end
  -- active mutagens (p.muts = { [id] = until tick }, expired by the rewards tick)
  for id in pairs(p.muts or {}) do
    for _, e in ipairs(MUT[id] and MUT[id].effects or {}) do out[#out + 1] = e end
  end
  return out
end

--- Cached totals (without conditions) of a profile.
function Apply.stats(p)
  if not p.stats then p.stats = Stats.total(tcfg, p.talents, {}, Apply.extra(p)) end
  return p.stats
end

local function low_health(c) return c.health < c.max_health * rcfg.low_health end

function Apply.resize_satchel(player, p)
  local inv = Satchel.get(player)
  local want = pcfg.satchel.slots + (Apply.stats(p).val.satchel_slots or 0)
  -- Heat pressure small_satchel (M8): fewer slots inside that dungeon
  local here = Where.dungeon(player.physical_surface_index)
  if here and here.satchel_mult then want = math.floor(want * here.satchel_mult) end
  if #inv == want then return end
  if want < #inv then
    inv.sort_and_merge()
    want = math.max(want, #inv - inv.count_empty_stacks())
  end
  inv.resize(want)
end

--- Recomputes the totals and applies them to the current character.
function Apply.refresh(player)
  local p = Profile.get(player.index)
  local extra = Apply.extra(p)
  p.stats = Stats.total(tcfg, p.talents, {}, extra)
  local c = player.character
  if c and c.valid then
    local low = low_health(c)
    local target = low and Stats.total(tcfg, p.talents, { low_health = true }, extra).mods or p.stats.mods
    local applied = (p.applied and p.applied.unit == c.unit_number) and p.applied.mods or {}
    p.applied = { unit = c.unit_number, mods = Stats.apply(c, applied, target), low = low }
  end
  Apply.resize_satchel(player, p)
end

--- Periodic check (rcfg.condition_period): a new character, or Adrenaline's threshold crossed.
function Apply.tick()
  for _, player in pairs(game.connected_players) do
    local c = player.character
    local p = c and Profile.peek(player.index)
    if p and (next(p.talents) or p.applied) then
      local a = p.applied
      if not a or a.unit ~= c.unit_number or ((p.talents.adrenaline or 0) > 0 and a.low ~= low_health(c)) then
        Apply.refresh(player)
      end
    end
  end
end

return Apply
