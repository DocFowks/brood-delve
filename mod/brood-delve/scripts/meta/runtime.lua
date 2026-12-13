-- Meta systems at runtime (M8): Codex kills and pages, Hall of Delves, hive adaptation tally, Heat effects on
-- the satchel, Incursions from raging lairs, Hive Speaker keystone.
local ccfg = require("prototypes.config.codex")
local acfg = require("prototypes.config.adaptation")
local icfg = require("prototypes.config.incursions")
local pcfg = require("prototypes.config.population")
local hash = require("scripts.core.hash")
local Rng = require("scripts.core.rng")
local Codex = require("scripts.meta.codex")
local Adapt = require("scripts.meta.adapt")
local Rooms = require("scripts.dungeon.rooms")
local Boss = require("scripts.dungeon.boss")
local Registry = require("scripts.lair.registry")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local Powers = require("scripts.rpg.powers")
local Progress = require("scripts.rpg.progress")
local Where = require("scripts.rpg.where")
local Sound = require("scripts.core.sound")
local Damage = require("scripts.rpg.damage")
local Aftermath = require("scripts.rewards.aftermath")

local Meta = {}

local function players_in(inst)
  local out = {}
  for _, p in pairs(game.connected_players) do
    if p.physical_surface_index == inst.surface_index and p.character then out[#out + 1] = p end
  end
  return out
end

local function flag(player, key)
  local p = Profile.peek(player.index)
  return p ~= nil and Apply.stats(p).flags[key] ~= nil
end

--- Does a player of this force have the Hive Speaker keystone?
function Meta.speaker(force)
  for _, player in pairs(force.players) do if flag(player, "hive_speaker") then return true end end
  return false
end

-- Codex ---------------------------------------------------------------------------------------------

local function codex(player)
  local p = Profile.get(player.index)
  p.codex = p.codex or { kills = {}, seen = { themes = {}, affixes = {}, bosses = {} } }
  return p.codex
end

local function credit(player, species)
  local c = codex(player)
  local before = c.kills[species] or 0
  c.kills[species] = before + 1
  local t = Codex.tier(ccfg, before + 1)
  if t > Codex.tier(ccfg, before) then
    player.print({ "bd-meta.codex-tier", { "entity-name." .. species }, tostring(t),
      string.format("%d", Codex.bonus(ccfg, before + 1) * 100) })
    Sound.player(player, "codex_tier")
  end
end

--- Damage bonus of a player against an entity (Codex kill tiers of its species).
function Meta.codex_bonus(player, entity)
  local p = Profile.peek(player.index)
  local kills = p and p.codex and p.codex.kills[Codex.species(ccfg, entity.name)]
  return kills and Codex.bonus(ccfg, kills) or 0
end

local function died(inst, entity, e)
  if not (entity.type == "unit" or entity.type == "unit-spawner" or entity.type == "turret") then return end
  local species = Codex.species(ccfg, entity.name)
  local player = Progress.owner(e and e.cause)
  if player then credit(player, species)
  else for _, p in ipairs(players_in(inst)) do credit(p, species) end end
end

local function mark_seen(player, inst)
  local s = codex(player).seen
  s.themes[inst.theme] = true
  for _, a in ipairs(inst.affixes or {}) do s.affixes[a] = true end
end

-- Hall of Delves --------------------------------------------------------------------------------------

Boss.listeners[#Boss.listeners + 1] = function(inst, b)
  local names = {}
  for _, p in ipairs(players_in(inst)) do
    names[#names + 1] = p.name
    codex(p).seen.bosses[b.id] = true
  end
  table.sort(names)
  if Codex.record(storage.hall, inst.lair_id, inst.heat or 0, game.tick, names) then
    for _, p in ipairs(players_in(inst)) do
      p.print({ "bd-meta.hall-record", tostring(inst.heat or 0), inst.lair_id })
      Sound.player(p, "hall_record")
    end
  end
end

-- Adaptation ---------------------------------------------------------------------------------------------

--- on_entity_damaged (dungeon creatures): damage per type dealt by any non-hive force.
function Meta.on_entity_damaged(e)
  local entity, force = e.entity, e.force
  if not (force and entity.valid and entity.force.name == pcfg.force) or force.name == pcfg.force or force.name == "enemy" then return end
  if not Where.dungeon(entity.surface_index) then return end
  Adapt.add(storage.hive.adaptation, e.damage_type.name, e.final_damage_amount)
end
Meta.damaged_filters = { { filter = "type", type = "unit" }, { filter = "type", type = "turret" },
                         { filter = "type", type = "unit-spawner" } }

function Meta.tick_decay() Adapt.decay(acfg, storage.hive.adaptation) end

-- Surface changes: pages seen, satchel size (Heat pressure small_satchel) ---------------------------------------

function Meta.on_changed_surface(e)
  local player = game.get_player(e.player_index)
  if not player then return end
  local inst = Where.dungeon(player.physical_surface_index)
  if inst then mark_seen(player, inst) end
  Apply.resize_satchel(player, Profile.get(player.index))
end

-- Hive Speaker ---------------------------------------------------------------------------------------------

local function near_lair(player)
  local pos = player.physical_position
  local cx, cy = math.floor(pos.x / 32), math.floor(pos.y / 32)
  for dx = -1, 1 do
    for dy = -1, 1 do
      local lair = Registry.at_chunk(player.physical_surface_index, cx + dx, cy + dy)
      if lair and lair.state ~= "removed" and lair.state ~= "purged"
        and (lair.position.x - pos.x) ^ 2 + (lair.position.y - pos.y) ^ 2 <= icfg.speaker_radius ^ 2 then
        return lair
      end
    end
  end
end

local function tick_speakers()
  for _, player in pairs(game.connected_players) do
    if player.character and not Where.dungeon(player.physical_surface_index) and flag(player, "hive_speaker")
      and near_lair(player) then
      local p = Profile.get(player.index)
      p.invuln_until = math.max(p.invuln_until or 0, game.tick + 75)
      Powers.update_shield(player, p)
    end
  end
end

-- Incursions ---------------------------------------------------------------------------------------------

local function interval() return settings.global["bd-incursion-interval-minutes"].value * 3600 end

local function roster(tier)
  local out = {}
  for _, r in ipairs(icfg.roster) do if tier >= r.min_tier and tier <= r.max_tier then out[#out + 1] = r.name end end
  return out
end

--- Sends a war party from a lair to the nearest player structure. Returns the group, or nil, reason.
function Meta.incursion(lair)
  local entity = lair.entity
  if not (entity and entity.valid) then return nil, "no-entrance" end
  local surface = entity.surface
  local target = surface.find_nearest_enemy({ position = lair.position, max_distance = icfg.search_radius, force = "enemy" })
  if not target then return nil, "no-target" end
  local n = math.min(icfg.units_max, icfg.units_base + icfg.units_per_tier * lair.tier)
  if Meta.speaker(target.force) then n = math.max(1, math.floor(n * icfg.speaker_mult)) end
  local names = roster(lair.tier)
  if #names == 0 then return nil, "no-roster" end
  storage.incursions.count = (storage.incursions.count or 0) + 1
  local rng = Rng.new(hash.combine(lair.seed, "incursion", storage.incursions.count))
  local group = surface.create_unit_group({ position = lair.position, force = "enemy" })
  local made = 0
  for _ = 1, n do
    local name = rng:pick(names)
    local pos = surface.find_non_colliding_position(name, lair.position, icfg.spawn_radius, 0.5)
    local u = pos and surface.create_entity({ name = name, position = pos, force = "enemy" })
    if u then group.add_member(u); made = made + 1 end
  end
  if made == 0 then group.destroy(); return nil, "no-room" end
  group.set_command({ type = defines.command.attack_area, destination = target.position, radius = icfg.attack_radius })
  group.start_moving()
  local gps = string.format("[gps=%d,%d,%s]", math.floor(lair.position.x), math.floor(lair.position.y), surface.name)
  target.force.print({ "bd-meta.incursion", lair.id, tostring(made), gps })
  Sound.force(target.force, "incursion")
  return group, made, target
end

--- Every second: at the interval, queue the raging lairs, then send one Incursion per call.
local function tick_incursions()
  local st = storage.incursions
  if not settings.global["bd-enable-incursions"].value then return end
  if not st.next_tick then st.next_tick = game.tick + interval() end
  if game.tick >= st.next_tick then
    st.next_tick = game.tick + interval()
    st.queue = {}
    for id, lair in pairs(storage.lairs) do if lair.state == "raging" then st.queue[#st.queue + 1] = id end end
    table.sort(st.queue)
  end
  local id = st.queue and table.remove(st.queue, 1)
  local lair = id and storage.lairs[id]
  if lair and lair.state == "raging" then Meta.incursion(lair) end
end

--- Hive Speaker: wellheads of the force give more Ichor (called by Aftermath on each finished craft batch).
function Meta.outpost_bonus(force) return Meta.speaker(force) and icfg.outpost_bonus or 0 end

function Meta.tick_60()
  tick_speakers()
  tick_incursions()
end

Rooms.hooks.died[#Rooms.hooks.died + 1] = died
Damage.codex_bonus = Meta.codex_bonus
Aftermath.outpost_bonus = Meta.outpost_bonus

return Meta
