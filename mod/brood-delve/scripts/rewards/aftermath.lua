-- After the boss (M7): the lair is cleared, then a player claims it (Ichor outpost that needs upkeep) or
-- purges it (double loot at the entrance, nearby nests destroyed, local evolution lowered, permanent force
-- bonuses). storage.aftermath = { evo_log = { [surface] = {...} }, bonus = { [force] = { [key] = total } },
-- pity = { [force] = misses } }; lair.outpost = { entity, last_done, last_tick }.
local mcfg = require("prototypes.config.materials")
local lcfg = require("prototypes.config.loot")
local R = require("scripts.rewards.rules")
local Loot = require("scripts.loot.roll")
local Lifecycle = require("scripts.lair.lifecycle")
local Visual = require("scripts.lair.visual")
local Registry = require("scripts.lair.registry")
local Echo = require("scripts.dungeon.echo")
local Log = require("scripts.core.log")
local hash = require("scripts.core.hash")

local Aftermath = {}

local function st()
  storage.aftermath = storage.aftermath or { evo_log = {}, bonus = {}, pity = {} }
  return storage.aftermath
end

--- Adds the force bonuses of a milestone ("purge" | "boss"), capped; returns { key = delta }.
function Aftermath.bonus(force, milestone)
  local s = st()
  s.bonus[force.name] = s.bonus[force.name] or {}
  local out = {}
  for _, b in ipairs(mcfg.force_bonuses[milestone]) do
    local d = R.bonus(s.bonus[force.name], b)
    if d > 0 then force[b.key] = force[b.key] + d; out[b.key] = d end
  end
  return out
end

--- Schematic roll at a major cache (per force pity). Returns true when one drops.
function Aftermath.schematic(force, seed)
  local s = st()
  local got
  got, s.pity[force.name] = R.schematic(mcfg, seed, s.pity[force.name] or 0)
  return got
end

--- The boss is dead: the lair is cleared (the dungeon stays open until it expires).
function Aftermath.on_boss_killed(inst)
  local lair = Registry.get(inst.lair_id)
  if not lair or lair.state == "removed" or lair.state == "purged" or lair.state == "outpost" then return end
  Lifecycle.set_state(lair, "cleared")
  local force = game.forces.player
  Aftermath.bonus(force, "boss")
  force.print({ "bd-aftermath.cleared", lair.id })
end

--- Claim: an Ichor wellhead at the entrance; it must be fed (fish, wood, chitin) or the lair relapses.
--- force / who: the claiming force and the player's name (messages).
function Aftermath.claim(force, who, lair)
  if lair.state ~= "cleared" then return false end
  local surface = game.get_surface(lair.surface_index)
  local pos = surface.find_non_colliding_position(mcfg.outpost.wellhead,
    { lair.position.x + 4, lair.position.y + 3 }, 12, 0.5)
  if not pos then return false end
  local e = surface.create_entity({ name = mcfg.outpost.wellhead, position = pos, force = force })
  if not e then return false end
  e.destructible = true
  e.minable_flag = false
  lair.state = "outpost"
  lair.outpost = { entity = e, last_done = 0, last_tick = game.tick }
  Visual.update_light(lair); Visual.refresh_tags(lair)
  force.print({ "bd-aftermath.claimed", who, lair.id })
  return true
end

--- Upkeep check (on_nth_tick outpost.poll): fed outposts produce; starved ones relapse to awake.
--- Hive Speaker hook (M8, set by scripts.meta.runtime): extra Ichor fraction of a force's wellheads.
Aftermath.outpost_bonus = nil

function Aftermath.tick()
  local starve = settings.global["bd-outpost-starve-minutes"].value * 3600
  for _, lair in pairs(storage.lairs) do
    local o = lair.state == "outpost" and lair.outpost
    if o then
      local e = o.entity
      if not (e and e.valid) then
        Aftermath.relapse(lair, "bd-aftermath.wellhead-lost")
      elseif e.products_finished > o.last_done then
        local bonus = Aftermath.outpost_bonus and Aftermath.outpost_bonus(e.force) or 0
        local recipe = bonus > 0 and e.get_recipe()
        local out = recipe and recipe.products[1]
        if out and out.type == "fluid" then
          e.insert_fluid({ name = out.name, amount = (e.products_finished - o.last_done) * (out.amount or 0) * bonus })
        end
        o.last_done, o.last_tick = e.products_finished, game.tick
      elseif game.tick - o.last_tick >= starve then
        Aftermath.relapse(lair, "bd-aftermath.starved")
      end
    end
  end
end

function Aftermath.relapse(lair, why)
  local o = lair.outpost
  if o and o.entity and o.entity.valid then
    local inv = o.entity.get_inventory(defines.inventory.crafter_input)
    if inv and not inv.is_empty() then
      for i = 1, #inv do
        if inv[i].valid_for_read then
          o.entity.surface.spill_item_stack({ position = o.entity.position, stack = inv[i], enable_looted = true })
        end
      end
    end
    o.entity.destroy()
  end
  lair.outpost = nil
  lair.state = "cleared"
  Lifecycle.set_state(lair, "awake")
  Lifecycle.wake(lair)
  game.forces.player.print({ why, lair.id })
end

--- Purge: loot x purge_loot_mult in a chest at the entrance, nests destroyed around it, local evolution lowered
--- (capped per hour), permanent force bonuses, the entrance removed.
function Aftermath.purge(force, who, lair)
  if lair.state ~= "cleared" then return false end
  local surface = game.get_surface(lair.surface_index)
  local p = mcfg.purge
  local items = Loot.roll(lcfg, { tier = lair.tier, theme = lair.theme, major = true,
    seed = hash.combine(lair.seed, "purge"), mult = p.loot_mult * settings.global["bd-loot-multiplier"].value })
  local chest = surface.create_entity({ name = p.chest, force = force,
    position = surface.find_non_colliding_position(p.chest, lair.position, 10, 0.5) or lair.position })
  for _, it in ipairs(items) do
    local n = chest and chest.insert(it) or 0
    if n < it.count then
      surface.spill_item_stack({ position = lair.position, stack = { name = it.name, count = it.count - n }, enable_looted = true })
    end
  end
  local nests = 0
  for _, e in ipairs(surface.find_entities_filtered({ position = lair.position, radius = p.radius,
      type = { "unit-spawner", "turret" }, force = "enemy" })) do
    if e.valid then e.die(force); nests = nests + 1 end
  end
  local s = st()
  s.evo_log[surface.index] = s.evo_log[surface.index] or {}
  local drop = R.purge_evo(mcfg, s.evo_log[surface.index], game.tick, lair.tier)
  local enemy = game.forces.enemy
  if drop > 0 then enemy.set_evolution_factor(math.max(0, enemy.get_evolution_factor(surface) - drop), surface) end
  local bonus = Aftermath.bonus(force, "purge")
  Echo.on_lair_removed(lair)
  Visual.destroy(lair)
  if lair.entity and lair.entity.valid then lair.entity.destroy() end
  lair.state = "purged"
  Log.info(("lair %d purged: %d nests, evolution -%.3f"):format(lair.id, nests, drop))
  force.print({ "bd-aftermath.purged", who, lair.id, tostring(nests), ("%.1f"):format(drop * 100) })
  return true, { nests = nests, evo = drop, bonus = bonus, items = items }
end

return Aftermath
