-- Dungeon population at runtime: the bd-brood force, room planning (one room per tick), entry triggers,
-- budgeted spawning, "cleared" rooms and the elite affixes.
-- inst.pop = { i (next room to plan), rooms = { [id] = { state = asleep|active|cleared, plan, next, alive } },
--              cell_room = { ["cx:cy"] = id }, queue = { room ids being spawned }, kills, cleared }
local hash = require("scripts.core.hash")
local Log = require("scripts.core.log")
local cfg = require("prototypes.config.population")
local dcfg = require("prototypes.config.dungeon")
local Population = require("scripts.dungeon.gen.population")
local Materialize = require("scripts.dungeon.materialize")
local Progress = require("scripts.rpg.progress")
local Adorn = require("scripts.fx.adorn")

local Abilities = require("scripts.rpg.abilities")

local Spawn = {}

-- Set by scripts/dungeon/rooms.lua (no require cycle): plan_ctx(inst, room, ctx), activate(inst, id, r),
-- cleared(inst, id), created(inst, entity, s).
Spawn.hooks = {}

local C = dcfg.cell

-- Force ----------------------------------------------------------------------------------

function Spawn.force()
  local f = game.forces[cfg.force]
  if not f then
    f = game.create_force(cfg.force)
    Log.info("force " .. cfg.force .. " created")
  end
  local enemy = game.forces.enemy
  f.set_friend(enemy, true); enemy.set_friend(f, true)
  f.set_cease_fire(enemy, true); enemy.set_cease_fire(f, true)
  return f
end

--- Surface settings for the dungeon population (called once the surface exists).
function Spawn.prepare_surface(inst, surface)
  surface.peaceful_mode = false
  Spawn.force().set_evolution_factor(math.min(1, inst.tier * cfg.evolution_per_tier), surface)
end

-- Planning (phase "population" of the instance) -------------------------------------------

function Spawn.start_plan(inst)
  inst.pop = { i = 1, rooms = {}, cell_room = {}, queue = {}, kills = 0, cleared = 0 }
  for _, room in ipairs(inst.layout.rooms) do
    for _, c in ipairs(room.cells) do inst.pop.cell_room[c[1] .. ":" .. c[2]] = room.id end
  end
end

--- Planning step (one per tick). Returns true when every room is planned.
function Spawn.step_plan(inst)
  local pop, rooms = inst.pop, inst.layout.rooms
  local ctx = { seed = hash.combine(inst.run_seed, "pop"), tier = inst.tier, theme = inst.theme, cfg = cfg, dcfg = dcfg }
  -- a room takes one tick per cell (floor and candidates), then one for the purchase (~1 ms at most)
  local room = rooms[pop.i]
  if not room then return true end
  if room.role ~= "antechamber" and not (pop.prep and pop.prep.done) then
    local done
    pop.prep, done = Population.prepare(inst.layout, room, cfg, pop.prep)
    pop.prep.done = done
    return false
  end
  if Spawn.hooks.plan_ctx then Spawn.hooks.plan_ctx(inst, room, ctx) end
  local plan = Population.plan_room(inst.layout, room, ctx, pop.prep)
  pop.prep = nil
  pop.rooms[room.id] = { state = #plan.spawns > 0 and "asleep" or "cleared", plan = plan, next = 1, alive = 0 }
  pop.i = pop.i + 1
  return rooms[pop.i] == nil
end

-- Triggers (on_nth_tick trigger_period) ----------------------------------------------------

local function room_at(inst, position)
  local gx = math.floor(position.x) - inst.ox * C
  local gy = math.floor(position.y) - inst.oy * C
  local id = inst.pop.cell_room[math.floor(gx / C) .. ":" .. math.floor(gy / C)]
  if not id then return nil end
  local room = inst.layout.rooms[id]
  local m = cfg.trigger_margin
  local x0, y0 = room.x * C + m, room.y * C + m
  local x1, y1 = (room.x + room.size) * C - 1 - m, (room.y + room.size) * C - 1 - m
  if gx < x0 or gy < y0 or gx > x1 or gy > y1 then return nil end
  return id
end
Spawn.room_at = room_at

function Spawn.activate(inst, id)
  local r = inst.pop.rooms[id]
  if not r or r.state ~= "asleep" then return false end
  r.state = "active"
  inst.pop.queue[#inst.pop.queue + 1] = id
  if Spawn.hooks.activate then Spawn.hooks.activate(inst, id, r) end
  return true
end

function Spawn.room_state(inst, id)
  local r = inst.pop and inst.pop.rooms[id]
  return r and r.state
end

function Spawn.tick_triggers()
  for _, inst in pairs(storage.instances) do
    if inst.pop and inst.pop.rooms and (inst.state == "ready" or inst.state == "empty") and inst.surface_index then
      for _, player in pairs(game.connected_players) do
        local p = storage.players[player.index]
        local masked = p and p.abilities and Abilities.active(p.abilities, "mask", game.tick)
        if player.physical_surface_index == inst.surface_index and player.character and not masked then
          local id = room_at(inst, player.physical_position)
          if id then Spawn.activate(inst, id) end
        end
      end
    end
  end
end

-- Spawning (every tick, budgeted) -----------------------------------------------------------

local function label(entity, s)
  local a = cfg.elite.affixes[s.affix]
  return rendering.draw_text({
    text = { "", s.label, " — ", { "bd.affix-" .. s.affix } },
    surface = entity.surface, target = { entity = entity, offset = { 0, -2.2 } },
    color = a.color, scale = 1.1, alignment = "center", use_rich_text = false,
  })
end

--- Creates one planned spawn (registered for the room's "cleared" state). Returns the entity or nil.
function Spawn.create(inst, surface, force, room_id, s)
  local name = s.name
  -- hive adaptation (M8): plain units take the variant resisting the damage type the players use most
  if inst.adapt and not s.elite and s.kind == "unit" then
    local v = "bd-" .. s.name .. "-adapt-" .. inst.adapt
    if prototypes.entity[v] then name = v end
  end
  local entity = surface.create_entity({ name = name, position = Materialize.world(inst, s.x, s.y), force = force })
  if not entity then return end
  if s.ammo then entity.insert({ name = s.ammo.name, count = s.ammo.count }) end
  local reg = script.register_on_object_destroyed(entity)
  storage.pop_regs[reg] = { inst = inst.id, room = room_id }
  local r = inst.pop.rooms[room_id]
  r.alive = r.alive + 1
  if s.elite then
    local rec = { inst = inst.id, affix = s.affix, entity = entity, label = s.label, key = room_id .. ":" .. r.next }
    if s.affix == "shielded" then rec.shield = entity.max_health * cfg.elite.affixes.shielded.shield_hp_mult end
    label(entity, s)
    Adorn.elite(entity, s.affix)
    storage.elites[entity.unit_number] = rec
  elseif name ~= s.name then
    Adorn.adapted(entity, inst.adapt)
  end
  if Spawn.hooks.created then Spawn.hooks.created(inst, entity, s) end
  return entity
end
local create = Spawn.create

function Spawn.tick_spawns()
  local budget = cfg.spawn_per_tick
  for _, inst in pairs(storage.instances) do
    local pop = inst.pop
    local surface = pop and pop.queue and pop.queue[1] and inst.surface_index and game.get_surface(inst.surface_index)
    if surface then
      local force = game.forces[cfg.force]
      while budget > 0 and pop.queue[1] do
        local id = pop.queue[1]
        local r = pop.rooms[id]
        local s = r.plan.spawns[r.next]
        if not s then
          table.remove(pop.queue, 1)
          if r.alive == 0 then Spawn.mark_cleared(inst, id) end
        elseif r.wave and (s.wave or 1) > r.wave then
          table.remove(pop.queue, 1) -- next wave: scripts/dungeon/rooms.lua requeues the room
          r.waiting = true
        else
          create(inst, surface, force, id, s)
          r.next = r.next + 1
          budget = budget - 1
        end
      end
      if budget <= 0 then return end
    end
  end
end

function Spawn.mark_cleared(inst, id)
  local r = inst.pop.rooms[id]
  if r.state == "cleared" then return end
  r.state = "cleared"
  inst.pop.cleared = inst.pop.cleared + 1
  local total, threat = 0, 0
  for _, x in pairs(inst.pop.rooms) do
    if #x.plan.spawns > 0 then total, threat = total + 1, threat + x.plan.spent end
  end
  for _, player in pairs(game.connected_players) do
    if player.physical_surface_index == inst.surface_index then
      player.print({ "bd.room-cleared", tostring(inst.pop.cleared), tostring(total) })
    end
  end
  if Spawn.hooks.cleared then Spawn.hooks.cleared(inst, id) end
  local all = inst.pop.cleared >= total and not inst.pop.all_cleared
  if all then inst.pop.all_cleared = true end
  Progress.on_room_cleared(inst, r.plan.spent, all and threat or nil)
end

--- A population entity leaves its room without dying (charmed): it no longer keeps the room open.
function Spawn.release(entity)
  local reg = script.register_on_object_destroyed(entity)
  local t = storage.pop_regs[reg]
  if not t then return end
  storage.pop_regs[reg] = nil
  local inst = storage.instances[t.inst]
  local r = inst and inst.pop and inst.pop.rooms[t.room]
  if not r then return end
  r.alive = r.alive - 1
  if r.alive <= 0 and r.plan.spawns[r.next] == nil and r.state == "active" then Spawn.mark_cleared(inst, t.room) end
end

--- on_object_destroyed: a population entity is gone (killed, mined, or its surface deleted).
function Spawn.on_object_destroyed(e)
  local t = storage.pop_regs[e.registration_number]
  if not t then return end
  storage.pop_regs[e.registration_number] = nil
  if e.useful_id then storage.elites[e.useful_id] = nil end
  local inst = storage.instances[t.inst]
  if not (inst and inst.pop and inst.state ~= "deleting") then return end
  local r = inst.pop.rooms[t.room]
  r.alive = r.alive - 1
  inst.pop.kills = inst.pop.kills + 1
  if r.alive <= 0 and r.plan.spawns[r.next] == nil and r.state == "active" then Spawn.mark_cleared(inst, t.room) end
end

-- Elite affixes -----------------------------------------------------------------------------

--- Event filters: every elite prototype name (on_entity_damaged also listens to characters).
function Spawn.elite_filters(with_characters)
  local f, seen = {}, {}
  for _, roster in pairs(cfg.rosters) do
    for _, e in ipairs(roster) do
      if (e.kind == "unit" or e.kind == "worm") and not seen[e.name] then
        seen[e.name] = true
        f[#f + 1] = { filter = "name", name = Population.elite_name(e.name) }
      end
    end
  end
  table.sort(f, function(a, b) return a.name < b.name end)
  if with_characters then f[#f + 1] = { filter = "type", type = "character" } end
  return f
end

local function heal(entity, amount)
  if entity.valid and entity.health > 0 then entity.health = math.min(entity.max_health, entity.health + amount) end
end

function Spawn.on_entity_damaged(e)
  local entity = e.entity
  if not entity.valid then return end
  if entity.type == "character" then
    local cause = e.cause
    local rec = cause and cause.valid and cause.unit_number and storage.elites[cause.unit_number]
    if not (rec and rec.affix == "vampiric") then return end
    local a = cfg.elite.affixes.vampiric
    local amount = e.final_damage_amount * a.leech
    heal(cause, amount)
    for _, other in ipairs(cause.surface.find_entities_filtered({ position = cause.position, radius = a.radius,
      force = cfg.force })) do
      if other ~= cause and other.unit_number and storage.elites[other.unit_number] then heal(other, amount) end
    end
    return
  end
  local rec = entity.unit_number and storage.elites[entity.unit_number]
  if rec and rec.shield and rec.shield > 0 and e.final_health > 0 then
    local absorbed = math.min(rec.shield, e.final_damage_amount)
    rec.shield = rec.shield - absorbed
    heal(entity, absorbed)
  end
end

--- Signature weapons (Shard gun): the elite's shield, if any, is gone. Returns the shield removed (0 if none).
function Spawn.break_shield(unit_number)
  local rec = unit_number and storage.elites[unit_number]
  if not (rec and rec.shield and rec.shield > 0) then return 0 end
  local removed = rec.shield
  rec.shield = 0
  return removed
end

local function family(base)
  if base:find("spitter", 1, true) then return "spitter" end
  if base:find("worm", 1, true) then return "worm" end
  return "biter"
end

function Spawn.on_entity_died(e)
  local entity = e.entity
  local rec = entity.unit_number and storage.elites[entity.unit_number]
  if not rec then return end
  local surface, pos = entity.surface, entity.position
  if rec.affix == "splitter" then
    local a = cfg.elite.affixes.splitter
    local base = entity.name:match("^bd%-(.+)%-elite$") or ""
    local child = cfg.elite.split_into[family(base)]
    for i = 1, a.count do
      local p = surface.find_non_colliding_position(child, { pos.x + i - 1.5, pos.y }, 3, 0.5)
      if p then surface.create_entity({ name = child, position = p, force = cfg.force }) end
    end
  elseif rec.affix == "molten" then
    local a = cfg.elite.affixes.molten
    for i = 1, a.flames do
      local ang = i / a.flames * 2 * math.pi
      surface.create_entity({ name = a.flame, position = { pos.x + math.cos(ang), pos.y + math.sin(ang) } })
    end
  end
end

--- Commander aura (on_nth_tick commander.period): speed sticker on the units around each commander.
function Spawn.tick_commanders()
  local a = cfg.elite.affixes.commander
  for _, rec in pairs(storage.elites) do
    local c = rec.entity
    if rec.affix == "commander" and c and c.valid then
      local units = c.surface.find_entities_filtered({ position = c.position, radius = a.radius, type = "unit",
        force = cfg.force, limit = 30 })
      for _, u in ipairs(units) do
        c.surface.create_entity({ name = a.sticker, position = u.position, target = u })
      end
    end
  end
end

return Spawn
