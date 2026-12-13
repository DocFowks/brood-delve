-- Experience at runtime: who gets credit for a kill, room and dungeon clears, factory xp, level ups.
local rcfg = require("prototypes.config.rpg")
local tcfg = require("prototypes.config.talents")
local Xp = require("scripts.rpg.xp")
local Sound = require("scripts.core.sound")
local Talents = require("scripts.rpg.talents")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local Notify = require("scripts.rpg.notify")
local Where = require("scripts.rpg.where")
local Fx = require("scripts.fx.fx")
local Drops = require("scripts.relics.drops")

local Progress = {}

local TURRETS = { ["ammo-turret"] = true, ["electric-turret"] = true, ["fluid-turret"] = true,
                  ["artillery-turret"] = true }

local function setting(name) return settings.global[name].value end

--- Adds xp (times bd-xp-multiplier unless raw). Returns the number of levels gained.
function Progress.grant(player, amount, raw)
  local p = Profile.get(player.index)
  if not raw then amount = amount * setting("bd-xp-multiplier") * (1 + (Apply.stats(p).val.xp_mult or 0)) end
  local gained = Xp.add(rcfg, p, amount, setting("bd-level-cap"))
  if gained > 0 then
    player.print({ "bd.level-up", tostring(p.level), tostring(Talents.available(tcfg, rcfg, p)) })
    Sound.player(player, "level_up")
    local c = player.character
    if c then
      player.create_local_flying_text({ text = { "bd.level-up-flying", tostring(p.level) }, position = c.position,
        surface = c.surface, color = { 1, 0.85, 0.3 } })
      Fx.play("lock-open", c.surface, c.position)
    end
  end
  Notify.changed(player)
  return gained
end

--- Loot multipliers of a player: bd-loot-multiplier and loot_mult (Salvager, Fortune).
function Progress.loot_mult(player, inst)
  return setting("bd-loot-multiplier") * (1 + (Apply.stats(Profile.get(player.index)).val.loot_mult or 0))
    * (inst and inst.reward_mult or 1)
end

--- The player credited for what `cause` did, and how: character | robot | companion | turret.
function Progress.owner(cause)
  if not (cause and cause.valid) then return end
  local t = cause.type
  if t == "character" then
    local pl = cause.player
    if pl then return pl, "character" end
    return
  end
  if t == "combat-robot" then
    local o = cause.combat_robot_owner
    if o and o.valid and o.player then return o.player, "robot" end
    return
  end
  if t == "unit" then
    local th = storage.thralls[cause.unit_number]
    if th then return game.get_player(th.owner), "companion" end
    return
  end
  if TURRETS[t] then
    local u = cause.last_user
    if u and u.valid then return u, "turret" end
  end
end

--- on_entity_died (units, turrets, spawners): kill xp and Bloodlust. Turrets and robots only count
--- in a dungeon, so the factory's defenses do not farm xp.
function Progress.on_entity_died(e)
  local player, kind = Progress.owner(e.cause)
  if not player then return end
  local entity = e.entity
  if not Where.hostile(player.force, entity.force) then return end
  if (kind == "turret" or kind == "robot") and not Where.dungeon(entity.surface_index) then return end
  local rec = entity.unit_number and storage.elites[entity.unit_number]
  local here = Where.dungeon(entity.surface_index)
  Progress.grant(player, Xp.kill(rcfg, entity.max_health, rec ~= nil) * (here and here.xp_mult or 1))
  local inst = rec and rec.key and storage.instances[rec.inst]
  if inst then Drops.elite(player, inst, rec.key, Progress.loot_mult(player, inst)) end
  local heal = Apply.stats(Profile.get(player.index)).val.kill_heal
  local c = player.character
  if heal and c and c.valid then c.health = math.min(c.max_health, c.health + heal * c.max_health) end
end

--- A room of `inst` is cleared (Spawn.mark_cleared): xp to every member on the surface, plus the
--- dungeon clear bonus once per descent when it was the last room.
function Progress.on_room_cleared(inst, room_threat, all_threat)
  for _, player in pairs(game.connected_players) do
    if player.physical_surface_index == inst.surface_index then
      local xm = inst.xp_mult or 1
      Progress.grant(player, rcfg.xp.k_room * room_threat * xm)
      if all_threat then
        Progress.grant(player, rcfg.xp.k_clear * inst.tier * all_threat * xm)
        player.print({ "bd.dungeon-cleared-xp" })
        local p = Profile.get(player.index)
        if Apply.stats(p).flags.recall_refresh and p.abilities.recall_run then
          p.abilities.recall_run = nil
          player.print({ "bd.recall-refreshed" })
        end
      end
    end
  end
end

function Progress.on_research_finished(e)
  if e.by_script or not setting("bd-factory-xp") then return end
  local r = e.research
  local amount = rcfg.xp.k_research * r.research_unit_count * math.max(1, r.level or 1)
  for _, player in pairs(r.force.connected_players) do Progress.grant(player, amount) end
end

function Progress.on_rocket_launched(e)
  if not setting("bd-factory-xp") then return end
  local silo = e.rocket_silo
  if not (silo and silo.valid) then return end
  for _, player in pairs(silo.force.connected_players) do Progress.grant(player, rcfg.xp.rocket) end
end

--- Event filters for kills: every enemy kind that gives xp.
Progress.filters = {
  { filter = "type", type = "unit" }, { filter = "type", type = "turret" }, { filter = "type", type = "unit-spawner" },
}

return Progress
