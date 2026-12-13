-- M7 runtime: material drops (chitin, samples, hive cores, schematics), mutagens, Insight analyzers,
-- Extraction Links, pheromone beacons, the portable fab and the materials of dungeon resources.
-- storage.rewards = { analyzers = { [unit] = entity }, beacons = { [unit] = entity }, insight = { [force] = window },
--                     links = { [unit] = { lair, out } }, fabs = { [player] = entity } }
local mcfg = require("prototypes.config.materials")
local mut_cfg = require("prototypes.config.mutagens")
local R = require("scripts.rewards.rules")
local Aftermath = require("scripts.rewards.aftermath")
local Rooms = require("scripts.dungeon.rooms")
local Materialize = require("scripts.dungeon.materialize")
local Boss = require("scripts.dungeon.boss")
local Satchel = require("scripts.dungeon.satchel")
local Caches = require("scripts.dungeon.caches")
local Instance = require("scripts.dungeon.instance")
local Registry = require("scripts.lair.registry")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local Powers = require("scripts.rpg.powers")
local A = require("scripts.rpg.abilities")
local hash = require("scripts.core.hash")

local Rewards = {}
local I = mcfg.items

local MUT = {}
for _, m in ipairs(mut_cfg.list) do MUT[m.item] = m end

local function st()
  storage.rewards = storage.rewards or { analyzers = {}, beacons = {}, insight = {}, links = {}, fabs = {} }
  return storage.rewards
end

local function val(player, key)
  local p = Profile.peek(player.index)
  return p and Apply.stats(p).val[key] or 0
end

local function players_in(inst)
  local out = {}
  for _, p in pairs(game.connected_players) do
    if p.physical_surface_index == inst.surface_index and p.character then out[#out + 1] = p end
  end
  return out
end

-- Drops ------------------------------------------------------------------------------------------

--- Gives items to a player's satchel (lost on death, secured on exit) or drops them on the ground.
local function give(player, entity, name, count)
  if count <= 0 then return end
  if player then Satchel.add(player, { { name = name, count = count } })
  else entity.surface.spill_item_stack({ position = entity.position, stack = { name = name, count = count }, enable_looted = true }) end
end

local function died(inst, entity, e)
  if not (entity.type == "unit" or entity.type == "unit-spawner" or entity.type == "turret") then return end
  local cause = e and e.cause
  local killer = cause and cause.valid and cause.type == "character" and cause.player or nil
  local harvest = killer and val(killer, "harvest") or 0
  if not killer then
    for _, p in ipairs(players_in(inst)) do harvest = math.max(harvest, val(p, "harvest")) end
  end
  local seed = hash.combine(inst.run_seed, "chitin", entity.unit_number or 0)
  give(killer, entity, I.chitin, R.chitin(mcfg, { seed = seed, tier = inst.tier, harvest = harvest }))
  if entity.unit_number and storage.elites[entity.unit_number] then
    give(killer, entity, I.xeno_sample, R.samples(mcfg, { seed = seed + 1, harvest = harvest }))
  end
end

--- Boss killed: a hive core to every party member, the lair is cleared.
Boss.listeners[#Boss.listeners + 1] = function(inst)
  for _, p in ipairs(players_in(inst)) do Satchel.add(p, { { name = I.hive_core, count = mcfg.drops.boss_hive_core } }) end
  Aftermath.on_boss_killed(inst)
end

--- Major cache opened: schematic with a pity timer (called by Caches.open).
function Rewards.on_major_cache(player, seed)
  if Aftermath.schematic(player.force, seed) then
    Satchel.add(player, { { name = I.schematic, count = 1 } })
    return { name = I.schematic, count = 1 }
  end
end

-- Mutagens ---------------------------------------------------------------------------------------

function Rewards.on_player_used_capsule(e)
  local m = MUT[e.item.name]
  local player = game.get_player(e.player_index)
  if m and player then
    local p = Profile.get(player.index)
    local rank = Apply.stats(p).val.mutagenesis or 0
    if rank < (m.talent or 0) then
      player.insert({ name = m.item, count = 1 })
      player.print({ "bd-mutagen.need-rank", { "bd-talent.name-mutagenesis" }, tostring(m.talent) })
      return
    end
    local ticks = math.floor(m.ticks * (1 + mut_cfg.duration_per_rank * rank))
    if m.action == "reveal" then
      local inst = Instance.at_surface(player.physical_surface_index)
      if inst then Powers.reveal(player.force, player.physical_surface, inst) end
    elseif m.action == "mask" then
      p.abilities.mask = { until_tick = game.tick + ticks, ready_at = game.tick + ticks, cooldown = 0 }
      Powers.update_shield(player, p)
    end
    if #m.effects > 0 then
      p.muts = p.muts or {}
      p.muts[m.id] = game.tick + ticks
      Apply.refresh(player)
    end
    player.print({ "bd-mutagen.used", { "item-name." .. m.item }, tostring(math.floor(ticks / 60)) })
  elseif e.item.name == "bd-portable-fab" and player then
    Rewards.deploy_fab(player)
  end
end

--- Mutagenesis: more mutagens per craft (fractional part carried over).
function Rewards.on_player_crafted_item(e)
  local m = MUT[e.item_stack.name]
  if not m then return end
  local player = game.get_player(e.player_index)
  local p = Profile.get(player.index)
  local rank = Apply.stats(p).val.mutagenesis or 0
  if rank <= 0 then return end
  p.mut_frac = (p.mut_frac or 0) + e.item_stack.count * mut_cfg.bonus_per_rank * rank
  local extra = math.floor(p.mut_frac)
  p.mut_frac = p.mut_frac - extra
  if extra > 0 then player.insert({ name = m.item, count = extra }) end
end

local function tick_mutagens()
  for index, p in pairs(storage.players) do
    if p.muts and next(p.muts) then
      local player = game.get_player(index)
      local changed = false
      for id, until_tick in pairs(p.muts) do
        if game.tick >= until_tick then p.muts[id] = nil; changed = true end
      end
      local regen = player and player.character and Apply.stats(p).val.regen
      if regen and regen > 0 then
        local c = player.character
        c.health = math.min(c.max_health, c.health + c.max_health * regen)
      end
      if changed and player then Apply.refresh(player) end
    end
  end
end

-- Portable fab ----------------------------------------------------------------------------------

function Rewards.deploy_fab(player)
  local s = st()
  if not Apply.stats(Profile.get(player.index)).flags.portable_fab then
    player.insert({ name = "bd-portable-fab", count = 1 })
    player.print({ "bd-mutagen.need-rank", { "bd-talent.name-portable_fab" }, "1" })
    return
  end
  local old = s.fabs[player.index]
  if old and old.valid then Rewards.pack_fab(player) end
  local pos = player.physical_surface.find_non_colliding_position("bd-portable-fab-machine", player.physical_position, 6, 0.5)
  if not pos then return end
  local e = player.physical_surface.create_entity({ name = "bd-portable-fab-machine", position = pos, force = player.force })
  if e then s.fabs[player.index] = e end
end

--- Takes the portable fab back (on leaving a dungeon, or when placed again): content to the player.
function Rewards.pack_fab(player)
  local s = st()
  local e = s.fabs[player.index]
  s.fabs[player.index] = nil
  if not (e and e.valid) then return end
  for _, id in ipairs({ defines.inventory.crafter_input, defines.inventory.crafter_output }) do
    local inv = e.get_inventory(id)
    if inv then
      for i = 1, #inv do if inv[i].valid_for_read then player.insert(inv[i]) end end
    end
  end
  e.destroy()
  player.insert({ name = "bd-portable-fab", count = 1 })
end

function Rewards.on_changed_surface(e)
  local player = game.get_player(e.player_index)
  local s = st()
  if player and s.fabs[player.index] and not Instance.at_surface(player.physical_surface_index) then Rewards.pack_fab(player) end
end

-- Insight ---------------------------------------------------------------------------------------

local function tick_insight()
  local s = st()
  local cap_setting = settings.global["bd-research-insight-cap"].value
  for un, e in pairs(s.analyzers) do
    if not e.valid then s.analyzers[un] = nil
    else
      local force = e.force
      local tech = force.current_research
      local out = e.get_inventory(defines.inventory.crafter_output)
      local sparks = out and out.get_item_count(I.spark) or 0
      if tech and sparks > 0 then
        s.insight[force.name] = s.insight[force.name] or {}
        -- cap: setting x the research's unit count, per hour window (0 = Insight off)
        local units = tech.research_unit_count
        local cap = math.floor(cap_setting * units)
        local take = R.insight_take(mcfg, s.insight[force.name], game.tick, sparks, cap)
        if take > 0 then
          out.remove({ name = I.spark, count = take })
          force.research_progress = math.min(1, force.research_progress + take * mcfg.insight.spark_units / units)
        end
      end
    end
  end
end

-- Extraction Link and pheromone beacon -------------------------------------------------------------

function Rewards.on_built(e)
  local entity = e.entity or e.destination
  if not (entity and entity.valid) then return end
  local s = st()
  if entity.name == mcfg.insight.analyzer then s.analyzers[entity.unit_number] = entity
  elseif entity.name == mcfg.beacon.entity then s.beacons[entity.unit_number] = entity
  elseif entity.name == mcfg.link.entity then Rewards.link(entity, e.player_index and game.get_player(e.player_index)) end
end

--- Links an Extraction Link placed in a dungeon to its twin at the lair entrance (created on first use).
function Rewards.link(entity, player)
  local inst = Instance.at_surface(entity.surface_index)
  local lair = inst and Registry.get(inst.lair_id)
  if not lair then
    if player then player.print({ "bd-link.outside" }) end
    return false
  end
  local id = R.link_id(lair.id)
  entity.link_id = id
  local s = st()
  local out = lair.link_out
  if not (out and out.valid) then
    local surface = game.get_surface(lair.surface_index)
    local pos = surface.find_non_colliding_position(mcfg.link.entity,
      { lair.position.x + mcfg.link.offset[1], lair.position.y + mcfg.link.offset[2] }, 10, 0.5)
    out = pos and surface.create_entity({ name = mcfg.link.entity, position = pos, force = entity.force })
    if out then out.link_id = id; out.destructible = false; out.minable_flag = false; lair.link_out = out end
  end
  s.links[entity.unit_number] = { lair = lair.id }
  if player then player.print({ "bd-link.linked", lair.id }) end
  return out ~= nil
end

local function tick_beacons()
  local s = st()
  local b = mcfg.beacon
  for un, e in pairs(s.beacons) do
    if not e.valid then s.beacons[un] = nil
    elseif e.energy > 0 and e.status == defines.entity_status.working then
      local surface, pos = e.surface, e.position
      for dx = -b.radius_chunks, b.radius_chunks do
        for dy = -b.radius_chunks, b.radius_chunks do
          local p = { pos.x + dx * 32, pos.y + dy * 32 }
          local have = surface.get_pollution(p)
          if have > 0 then surface.pollute(p, -math.min(have, b.amount)) end
        end
      end
    end
  end
end

-- Dungeon resources: ichor vents and hive-ore veins --------------------------------------------------

Rooms.hooks.materialize[#Rooms.hooks.materialize + 1] = function(inst, surface, room, arch)
  if arch ~= "ore_vein" or not R.hive_ore(mcfg, inst.layout_seed, room.id, inst.tier) then return end
  -- turn the vein's ore into hive ore (same amounts)
  local x, y = Rooms.room_center(inst, room)
  local c = Materialize.world(inst, x, y)
  for _, ore in ipairs(surface.find_entities_filtered({ position = c, radius = 12, type = "resource" })) do
    if ore.prototype.resource_category == "basic-solid" then
      local amount, pos = ore.amount, ore.position
      ore.destroy()
      surface.create_entity({ name = I.hive_ore, position = pos, amount = amount })
    end
  end
end

-- Ticks --------------------------------------------------------------------------------------------

function Rewards.tick_60() tick_mutagens(); tick_insight() end
function Rewards.tick_beacons() tick_beacons() end

Rooms.hooks.died[#Rooms.hooks.died + 1] = died
Caches.on_major[#Caches.on_major + 1] = Rewards.on_major_cache

return Rewards
