-- Bosses (M6b): one per dungeon, in the boss chamber, picked from the theme and the run seed with two
-- mechanics (bosses/fsm.lua decides, this module acts). The boss wakes when the room activates, the room is
-- sealed with hive doors until it dies or the whole party is down; a boss bar shows name, health, phase.
-- Effective health = prototype health x hp_mult(tier): part of every hit is healed back. Shielded or
-- retreating: every hit is healed back.
-- inst.boss = { id, mechs, room, x, y, epithet, hp_mult, state = waiting|fight|dead, unit, entity, fsm,
--               sacs, pylons, doors, open, enraged }
local hash = require("scripts.core.hash")
local bcfg = require("prototypes.config.bosses")
local popcfg = require("prototypes.config.population")
local rpgcfg = require("prototypes.config.rpg")
local F = require("scripts.dungeon.bosses.fsm")
local Population = require("scripts.dungeon.gen.population")
local Materialize = require("scripts.dungeon.materialize")
local Spawn = require("scripts.dungeon.spawn")
local Rooms = require("scripts.dungeon.rooms")
local Xp = require("scripts.rpg.xp")
local Sound = require("scripts.core.sound")
local Adorn = require("scripts.fx.adorn")
local Progress = require("scripts.rpg.progress")

local Boss = {}

local K = 4096
local BAR = bcfg.bar.name
local ACID_THEMES = { acid_wastes = true, fungal_warren = true }

--- boss_killed listeners: f(inst, boss) (Codex, M8).
Boss.listeners = {}

function Boss.proto(id) return "bd-boss-" .. id end

function Boss.name(b)
  return { "bd-boss.title", { "bd-boss." .. b.id }, { "bd-boss-epithet." .. b.epithet } }
end

local function surface_of(inst) return game.get_surface(inst.surface_index) end

local function players_in(inst)
  local out = {}
  for _, player in pairs(game.connected_players) do
    if player.physical_surface_index == inst.surface_index then out[#out + 1] = player end
  end
  return out
end

local function say(inst, msg)
  for _, player in ipairs(players_in(inst)) do player.print(msg) end
end

local function target_near(inst, pos)
  local best, bd
  for _, player in ipairs(players_in(inst)) do
    local c = player.character
    if c and c.valid then
      local d = (c.position.x - pos.x) ^ 2 + (c.position.y - pos.y) ^ 2
      if not bd or d < bd then best, bd = c, d end
    end
  end
  return best
end

local function units(inst)
  local list = {}
  for _, e in ipairs(Population.roster(popcfg, inst.theme, inst.tier)) do
    if e.kind == "unit" then list[#list + 1] = e.name end
  end
  return list
end

local function spawn_unit(inst, name, near)
  local surface = surface_of(inst)
  local pos = surface.find_non_colliding_position(name, near, 8, 0.5)
  if not pos then return end
  local u = surface.create_entity({ name = name, position = pos, force = popcfg.force })
  if not u then return end
  local t = target_near(inst, pos)
  if t and u.commandable then u.commandable.set_command({ type = defines.command.attack, target = t }) end
  return u
end

--- `variant`: suffix of a variant prototype "bd-<unit><variant>" used when it exists (broodlings).
local function spawn_units(inst, n, near, elite, variant)
  local list = units(inst)
  if #list == 0 then return end
  for _ = 1, n do
    local name = list[math.random(#list)]
    local v = variant and ("bd-" .. name .. variant)
    if v and prototypes.entity[v] then name = v
    elseif elite then name = Population.elite_name(name) end
    spawn_unit(inst, name, near)
  end
end

local function ring(center, n, radius, phase)
  local out = {}
  for i = 1, n do
    local a = (phase or 0) + 2 * math.pi * (i - 1) / n
    out[i] = { x = center.x + math.cos(a) * radius, y = center.y + math.sin(a) * radius }
  end
  return out
end

local function place_ring(inst, name, n, radius, force, list)
  local surface = surface_of(inst)
  for _, p in ipairs(ring({ x = inst.boss.x, y = inst.boss.y }, n, radius, math.random() * math.pi)) do
    local pos = surface.find_non_colliding_position(name, p, 4, 0.5)
    local e = pos and surface.create_entity({ name = name, position = pos, force = force })
    if e then list[#list + 1] = e end
  end
end

local function floor_spots(inst, n)
  local b = inst.boss
  local _, _, set = Rooms.room_center(inst, inst.layout.rooms[b.room])
  local keys = {}
  for k in pairs(set) do keys[#keys + 1] = k end
  local out = {}
  for _ = 1, math.min(n, #keys) do
    local k = keys[math.random(#keys)]
    local y = math.floor(k / K)
    out[#out + 1] = Materialize.world(inst, k - y * K, y)
  end
  return out
end

local function count_valid(list)
  local n = 0
  for _, e in ipairs(list or {}) do if e.valid then n = n + 1 end end
  return n
end

local function close(inst)
  local b = inst.boss
  b.doors = Rooms.place_doors(inst, Rooms.room_rows(inst, b.room))
  b.open = false
end

local function open(inst)
  local b = inst.boss
  for _, d in ipairs(b.doors or {}) do if d.valid then d.destroy() end end
  b.doors, b.open = {}, true
end

local function bar_destroy(player)
  if player.gui.top[BAR] then player.gui.top[BAR].destroy() end
end

local function bar_update(inst)
  local b = inst.boss
  for _, player in pairs(game.connected_players) do
    if b.state ~= "fight" or player.physical_surface_index ~= inst.surface_index then
      if player.physical_surface_index == inst.surface_index or b.state ~= "fight" then bar_destroy(player) end
    else
      local f = player.gui.top[BAR]
      if not f then
        f = player.gui.top.add({ type = "frame", name = BAR, direction = "horizontal" })
        f.add({ type = "sprite", name = "icon", sprite = "bd-boss-icon-" .. b.id, resize_to_sprite = false }).style.size = 48
        local v = f.add({ type = "flow", name = "v", direction = "vertical" })
        v.add({ type = "label", name = "title", caption = Boss.name(b) }).style.font = "heading-2"
        local bar = v.add({ type = "progressbar", name = "hp", value = 1 })
        bar.style.width = bcfg.bar.width
        bar.style.color = { 0.85, 0.15, 0.15 }
        v.add({ type = "label", name = "phase" })
      end
      local e = b.entity
      f.v.hp.value = (e and e.valid) and e.health / e.max_health or 0
      f.v.phase.caption = b.fsm.invulnerable and { "bd-boss.phase-shielded" }
        or (b.enraged and { "bd-boss.phase-enraged" } or { "bd-boss.phase-fight" })
    end
  end
end

local function respawn_at(inst, pos)
  local b = inst.boss
  local old = b.entity
  local surface = surface_of(inst)
  local p = surface.find_non_colliding_position(old.name, pos, 8, 0.5)
  if not p then return end
  if old.teleport(p) then return end
  local e = surface.create_entity({ name = old.name, position = p, force = old.force })
  if not e then return end
  e.health = old.health
  storage.boss_units[old.unit_number] = nil
  old.destroy()
  b.entity, b.unit = e, e.unit_number
  storage.boss_units[e.unit_number] = inst.id
end

-- FSM actions ------------------------------------------------------------------------------------

local function act(inst, a)
  local b = inst.boss
  local e = b.entity
  local def = bcfg.bosses[b.id]
  local sig = def.signature
  local M = bcfg.mechanics
  local surface = surface_of(inst)
  local k = a.kind
  if k == "sacs" then
    place_ring(inst, sig.sac_entity, a.n, bcfg.spread, popcfg.force, b.sacs)
  elseif k == "sac_spawn" then
    for _, s in ipairs(b.sacs) do
      if s.valid then spawn_units(inst, sig.sac_units, s.position, false, bcfg.broodling.suffix) end
    end
  elseif k == "charge" then
    if e.type == "unit" then
      surface.create_entity({ name = sig.charge_sticker, position = e.position, target = e })
      local t = target_near(inst, e.position)
      if t then e.commandable.set_command({ type = defines.command.attack, target = t }) end
    end
  elseif k == "enrage" then
    b.enraged = true
    if e.type == "unit" then surface.create_entity({ name = bcfg.enrage.sticker, position = e.position, target = e }) end
    say(inst, { "bd-boss.enraged", Boss.name(b) })
  elseif k == "acid_pool" then
    for _, player in ipairs(players_in(inst)) do
      local c = player.character
      if c and c.valid and Spawn.room_at(inst, c.position) == b.room then
        for _, p in ipairs(ring(c.position, a.n, 2.5, math.random() * math.pi)) do
          surface.create_entity({ name = sig.pool, position = p, force = popcfg.force })
        end
      end
    end
  elseif k == "retreat_on" then
    spawn_units(inst, a.n, e.position)
    say(inst, { "bd-boss.retreat", Boss.name(b) })
  elseif k == "satellites" then
    local list = {}
    local center = e.position
    for _, p in ipairs(ring(center, a.n, bcfg.satellite_radius, 0)) do
      local pos = surface.find_non_colliding_position(sig.satellite, p, 4, 0.5)
      local w = pos and surface.create_entity({ name = sig.satellite, position = pos, force = popcfg.force })
      if w then list[#list + 1] = w end
    end
    b.satellites = list
  elseif k == "burrow" then
    local spots = floor_spots(inst, 1)
    if spots[1] then respawn_at(inst, spots[1]) end
    say(inst, { "bd-boss.burrow", Boss.name(b) })
  elseif k == "pylons" then
    b.pylons = {}
    place_ring(inst, bcfg.pylon.entity, a.n, bcfg.pylon.radius, popcfg.force, b.pylons)
    if b.id == "corrupted_core" and not b.turrets then
      b.turrets = {}
      place_ring(inst, sig.turret, sig.turrets, bcfg.spread / 2, popcfg.force, b.turrets)
      for _, t in ipairs(b.turrets) do t.insert({ name = def.ammo, count = 50 }) end
    end
    say(inst, { "bd-boss.shielded", Boss.name(b) })
  elseif k == "shield_off" then
    say(inst, { "bd-boss.shield-down", Boss.name(b) })
  elseif k == "adds" then
    spawn_units(inst, math.floor(M.adds_waves.units.base + M.adds_waves.units.per_tier * inst.tier), e.position)
  elseif k == "hazard" then
    local name = ACID_THEMES[inst.theme] and M.arena_hazard.acid or M.arena_hazard.fire
    for _, p in ipairs(floor_spots(inst, a.n)) do surface.create_entity({ name = name, position = p, force = popcfg.force }) end
  elseif k == "elites" then
    spawn_units(inst, a.n, e.position, true)
  end
end

-- Hooks ------------------------------------------------------------------------------------------

local function materialize(inst, surface, room, arch)
  if arch ~= "boss_chamber" then return end
  local id, mechs = F.pick(bcfg, inst.theme, inst.run_seed)
  local dev = storage.dev and storage.dev.boss -- dev override: { id, mechs }
  if dev then id, mechs = dev.id or id, dev.mechs or mechs end
  local x, y = Rooms.room_center(inst, room)
  local w = Materialize.world(inst, x, y)
  inst.boss = { id = id, mechs = mechs, room = room.id, x = w.x, y = w.y, state = "waiting",
    epithet = hash.combine(inst.run_seed, "epithet") % bcfg.epithets + 1, hp_mult = F.hp_mult(bcfg, inst.tier),
    sacs = {}, pylons = {}, doors = {} }
end

--- Kill xp of the instance's boss entity (each party member gets it).
function Boss.xp(inst, e)
  return Xp.kill(rpgcfg, e.max_health * inst.boss.hp_mult, true) * bcfg.xp_mult * (inst.xp_mult or 1)
end

function Boss.wake(inst)
  local b = inst.boss
  if not b or b.state ~= "waiting" then return end
  local surface = surface_of(inst)
  local name = Boss.proto(b.id)
  local pos = surface.find_non_colliding_position(name, { b.x, b.y }, 10, 0.5) or { b.x, b.y }
  local e = surface.create_entity({ name = name, position = pos, force = popcfg.force })
  if not e then return end
  local def = bcfg.bosses[b.id]
  if def.ammo then e.insert({ name = def.ammo, count = 200 }) end
  b.entity, b.unit, b.state = e, e.unit_number, "fight"
  b.sigil = Adorn.boss(b.id, e)
  storage.boss_units[e.unit_number] = inst.id
  b.fsm = F.new(bcfg, b.id, b.mechs, game.tick)
  close(inst)
  say(inst, { "bd-boss.awakens", Boss.name(b) })
  for _, player in ipairs(players_in(inst)) do Sound.player(player, "boss_intro") end
  -- Heat pressure boss_enraged (M8): enraged from the start
  if inst.boss_enraged then
    b.enraged = true
    if e.type == "unit" then surface.create_entity({ name = bcfg.enrage.sticker, position = e.position, target = e }) end
    say(inst, { "bd-boss.enraged", Boss.name(b) })
  end
end

local function activate(inst, id)
  if inst.boss and inst.boss.room == id then Boss.wake(inst) end
end

local function tick(inst, surface, phase)
  local b = inst.boss
  if not b or b.state ~= "fight" then return end
  local e = b.entity
  if not (e and e.valid) then return end
  b.hp_known = e.health
  local def = bcfg.bosses[b.id]
  if def.ammo and e.get_item_count(def.ammo) < 20 then e.insert({ name = def.ammo, count = 100 }) end
  for _, t in ipairs(b.turrets or {}) do
    if t.valid and t.get_item_count(def.ammo) < 10 then t.insert({ name = def.ammo, count = 50 }) end
  end
  for _, a in ipairs(F.step(bcfg, b.fsm, { tick = game.tick, hp = e.health / e.max_health,
    sacs = count_valid(b.sacs), pylons = count_valid(b.pylons) })) do
    act(inst, a)
  end
  -- doors: open when the whole party is down, closed again when someone comes back in
  local alive, inside = false, false
  for _, player in ipairs(players_in(inst)) do
    local c = player.character
    if c and c.valid then
      alive = true
      if Spawn.room_at(inst, c.position) == b.room then inside = true end
    end
  end
  if not alive and not b.open then open(inst); say(inst, { "bd-boss.party-down" })
  elseif b.open and inside then close(inst) end
  bar_update(inst)
end

--- on_entity_damaged (bosses and characters): effective health, shields, enrage.
function Boss.on_entity_damaged(ev)
  local e = ev.entity
  if not (e and e.valid) then return end
  local iid = e.unit_number and storage.boss_units[e.unit_number]
  if iid then
    local inst = storage.instances[iid]
    local b = inst and inst.boss
    if not (b and b.fsm) then return end
    -- health before the hit: exact unless the hit overkilled, then the last health this module saw
    local before = ev.final_health > 0 and ev.final_health + ev.final_damage_amount or (b.hp_known or e.max_health)
    local after = b.fsm.invulnerable and before or before - ev.final_damage_amount / b.hp_mult
    if after > 0 then e.health = math.min(e.max_health, after) end
    b.hp_known = math.max(0, after)
    return
  end
  local cause = ev.cause
  if e.type == "character" and cause and cause.valid and cause.unit_number and storage.boss_units[cause.unit_number] then
    local inst = storage.instances[storage.boss_units[cause.unit_number]]
    if inst and inst.boss and inst.boss.enraged and ev.final_health > 0 then
      local extra = ev.final_damage_amount * (bcfg.enrage.damage_mult - 1)
      if e.health > extra then e.health = e.health - extra else e.die(cause.force, cause) end
    end
  end
end

--- on_entity_died (bosses): doors open, kill xp to the whole party, boss_killed listeners.
function Boss.on_entity_died(ev)
  local e = ev.entity
  local iid = e.unit_number and storage.boss_units[e.unit_number]
  if not iid then return end
  storage.boss_units[e.unit_number] = nil
  local inst = storage.instances[iid]
  local b = inst and inst.boss
  if not b then return end
  b.state = "dead"
  open(inst)
  bar_update(inst)
  local xp = Boss.xp(inst, e)
  for _, player in ipairs(players_in(inst)) do Progress.grant(player, xp) end
  storage.boss_kills[b.id] = (storage.boss_kills[b.id] or 0) + 1
  say(inst, { "bd-boss.slain", Boss.name(b) })
  for _, f in ipairs(Boss.listeners) do f(inst, b) end
end

--- A player leaves the dungeon surface: no boss bar outside.
function Boss.on_changed_surface(ev)
  local player = game.get_player(ev.player_index)
  if player then
    local inst = Rooms.inst_of(player.physical_surface_index)
    if not (inst and inst.boss and inst.boss.state == "fight") then bar_destroy(player) end
  end
end

Boss.filters = { { filter = "type", type = "character" } }
Boss.died_filters = {}
for id in pairs(bcfg.bosses) do
  Boss.filters[#Boss.filters + 1] = { filter = "name", name = Boss.proto(id) }
  Boss.died_filters[#Boss.died_filters + 1] = { filter = "name", name = Boss.proto(id) }
end

Rooms.hooks.materialize[#Rooms.hooks.materialize + 1] = materialize
Rooms.hooks.activate[#Rooms.hooks.activate + 1] = activate
Rooms.hooks.tick[#Rooms.hooks.tick + 1] = tick

return Boss
