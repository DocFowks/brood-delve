-- /bd-dev-pop: population, caches, satchel and echo checks for tools/factorio_rcon.py (admin, JSON replies).
--   plan <inst>                 planned budgets / spawns / caches and Population.validate
--   activate <inst> all|<room> [waves]  wakes rooms (as if a player walked in); every wave at once
--                               unless "waves"
--   check <inst>                spawned entities: force, tile under each one, elites and labels, rooms
--   kill <inst> <room>|all      kills the population of a room
--   affixes <inst>              spawns one elite per affix in the antechamber and tests each effect
--   cache <inst>                first connected player opens the first cache (teleported next to it)
--   satchel                     first connected player's satchel
--   echo <lair>                 echo cache records of a lair
--   take <inst>                 first connected player takes back their echo cache
local cfg = require("prototypes.config.population")
local dcfg = require("prototypes.config.dungeon")
local rooms_cfg = require("prototypes.config.rooms")
local Population = require("scripts.dungeon.gen.population")
local Instance = require("scripts.dungeon.instance")
local Materialize = require("scripts.dungeon.materialize")
local Spawn = require("scripts.dungeon.spawn")
local Caches = require("scripts.dungeon.caches")
local Echo = require("scripts.dungeon.echo")
local Satchel = require("scripts.dungeon.satchel")

local PopCommands = {}

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function room_area(inst, room)
  local C = dcfg.cell
  local x0, y0 = inst.ox * C + room.x * C, inst.oy * C + room.y * C
  return { { x0, y0 }, { x0 + room.size * C, y0 + room.size * C } }
end

local function plan(inst)
  local p, budget, spent, spawns, caches = inst.pop.rooms, 0, 0, 0, 0
  for _, r in pairs(p) do
    budget, spent = budget + r.plan.budget, spent + r.plan.spent
    spawns, caches = spawns + #r.plan.spawns, caches + #r.plan.caches
  end
  local plans = {}
  for id, r in pairs(p) do plans[id] = r.plan end
  local ok, why = Population.validate(inst.layout, plans, { cfg = cfg, tier = inst.tier,
    rcfg = rooms_cfg, archetypes = inst.archetypes })
  return { ok = ok, why = why, rooms = #inst.layout.rooms, budget = budget, spent = spent, spawns = spawns,
           caches = caches, placed_caches = table_size(inst.caches or {}) }
end

local function check(inst)
  local surface = Instance.surface(inst)
  local floor = {}
  for _, n in ipairs(dcfg.themes[inst.theme].floor) do floor[n] = true end
  -- walkable archetype tiles (M6a acid lake ford) also count as floor
  floor[rooms_cfg.archetypes.acid_lake.ford] = true
  local ents = surface.find_entities_filtered({ force = cfg.force })
  local off, elites, labels, off_names = 0, 0, 0, {}
  for _, e in ipairs(ents) do
    if not floor[surface.get_tile(e.position.x, e.position.y).name] then
      off = off + 1
      local k = e.name .. "@" .. surface.get_tile(e.position.x, e.position.y).name
      off_names[k] = (off_names[k] or 0) + 1
    end
    if e.name:find("%-elite$") then elites = elites + 1 end
  end
  for _, o in pairs(rendering.get_all_objects(script.mod_name)) do
    if o.valid and o.type == "text" and o.surface.index == surface.index and o.target.entity
      and o.target.entity.force.name == cfg.force then labels = labels + 1 end
  end
  local states, alive, planned, spawned = {}, 0, 0, 0
  for _, r in pairs(inst.pop.rooms) do
    states[r.state] = (states[r.state] or 0) + 1
    alive, planned, spawned = alive + r.alive, planned + #r.plan.spawns, spawned + r.next - 1
  end
  local wrong_force = 0
  for _, f in pairs(game.forces) do
    if f.name ~= cfg.force and f.name ~= "neutral" and f.name ~= "player" then
      wrong_force = wrong_force + surface.count_entities_filtered({ force = f, type = { "unit", "turret", "unit-spawner" } })
    end
  end
  return { entities = #ents, off_floor = off, off_names = off_names, elites = elites, labels = labels, states = states, alive = alive,
           planned = planned, spawned = spawned, queue = #inst.pop.queue, kills = inst.pop.kills,
           cleared = inst.pop.cleared, wrong_force = wrong_force, peaceful = surface.peaceful_mode,
           evolution = game.forces[cfg.force].get_evolution_factor(surface) }
end

local function kill(inst, which)
  local surface = Instance.surface(inst)
  local n = 0
  for _, room in ipairs(inst.layout.rooms) do
    if which == "all" or tonumber(which) == room.id then
      for _, e in ipairs(surface.find_entities_filtered({ area = room_area(inst, room), force = cfg.force })) do
        if e.valid then e.die(); n = n + 1 end
      end
    end
  end
  return { killed = n }
end

local function affixes(inst)
  local surface = Instance.surface(inst)
  local start = inst.layout.rooms[inst.layout.start]
  local C = dcfg.cell
  local cx, cy = start.x * C + C / 2, start.y * C + C / 2
  local out, i = {}, 0
  local made = {}
  for _, affix in ipairs({ "shielded", "splitter", "molten", "commander", "vampiric" }) do
    i = i + 1
    local s = { name = Population.elite_name("medium-biter"), base = "medium-biter", kind = "unit",
                x = cx - 8 + i * 3, y = cy + 8, elite = true, affix = affix, label = "Test" .. affix }
    made[affix] = Spawn.create(inst, surface, game.forces[cfg.force], inst.layout.start, s)
  end
  local sh = made.shielded
  local h0 = sh.health
  sh.damage(40, "player", "physical")
  out.shielded = { before = h0, after = sh.health, shield_left = storage.elites[sh.unit_number].shield }
  local count = function(name, p) return surface.count_entities_filtered({ name = name, position = p, radius = 6 }) end
  local p = made.splitter.position
  local before = count("small-biter", p)
  made.splitter.die()
  out.splitter = { children = count("small-biter", p) - before }
  p = made.molten.position
  made.molten.die()
  out.molten = { flames = count("fire-flame", p) }
  out.labels = 0
  for _, o in pairs(rendering.get_all_objects(script.mod_name)) do
    if o.valid and o.type == "text" and o.target.entity and o.target.entity.name:find("%-elite$") then out.labels = out.labels + 1 end
  end
  -- commander: a unit next to it gets the sticker on the next aura tick
  local u = surface.create_entity({ name = "small-biter", position = { made.commander.position.x + 1, made.commander.position.y },
    force = cfg.force })
  Spawn.tick_commanders()
  local st = 0
  for _, s in ipairs(u.stickers or {}) do if s.name == cfg.elite.affixes.commander.sticker then st = st + 1 end end
  out.commander = { sticker = st }
  -- vampiric: a character hit by the elite heals it (a bare character entity stands in for a player)
  local v = made.vampiric
  v.damage(60, "player", "physical")
  local hv = v.health
  local dummy = surface.create_entity({ name = "character", position = { v.position.x + 2, v.position.y }, force = "player" })
  dummy.damage(30, cfg.force, "physical", v, v)
  out.vampiric = { before = hv, after = v.health }
  dummy.destroy()
  return out
end

local function first_cache(inst)
  local ids = {}
  -- plain loot caches only: archetype caches (kind) hand their items straight to the inventory
  for id, c in pairs(inst.caches or {}) do if not c.kind then ids[#ids + 1] = id end end
  table.sort(ids)
  return ids[1] and inst.caches[ids[1]], ids[1]
end

function PopCommands.register(cmds)
  cmds:register("bd-dev-pop", function(ctx)
    local a = args(ctx.parameter)
    local sub = a[1]
    local reply = function(t) ctx.reply(helpers.table_to_json(t)) end
    local player = game.connected_players[1]
    if sub == "satchel" then
      reply({ items = player and Satchel.contents(player) or {} }); return
    end
    if sub == "echo" then
      local list = storage.echo_caches[tonumber(a[2] or "")] or {}
      local out = {}
      for index, rec in pairs(list) do
        out[#out + 1] = { player = index, items = #rec.items - rec.items.count_empty_stacks(),
          satchel = rec.satchel.get_contents(), gx = rec.gx, gy = rec.gy,
          entity = rec.entity and rec.entity.valid and { x = rec.entity.position.x, y = rec.entity.position.y,
            surface = rec.entity.surface.name } or nil }
      end
      reply({ echoes = out }); return
    end
    local inst = Instance.get(tonumber(a[2] or ""))
    if not (inst and inst.pop and inst.state ~= "generating") then reply({ ok = false, why = "no ready instance" }); return end
    if sub == "plan" then reply(plan(inst))
    elseif sub == "activate" then
      local n = 0
      for id in pairs(inst.pop.rooms) do
        if (a[3] == "all" or tonumber(a[3]) == id) and Spawn.activate(inst, id) then
          n = n + 1
          -- swarm halls: every wave at once (a[4] == "waves" keeps the waves)
          local r = inst.pop.rooms[id]
          if r.wave and a[4] ~= "waves" then r.wave = 1e9 end
        end
      end
      reply({ activated = n })
    elseif sub == "check" then reply(check(inst))
    elseif sub == "kill" then reply(kill(inst, a[3] or "all"))
    elseif sub == "affixes" then reply(affixes(inst))
    elseif sub == "where" then
      local w = Materialize.world(inst, 0, 0)
      reply({ ox = w.x, oy = w.y, room = player and Spawn.room_at(inst, player.physical_position) or nil })
    elseif sub == "goto" or sub == "goto-cache" then
      -- capture helper: next to an elite of this instance (else any dungeon enemy), or to the first cache
      if not player then reply({ ok = false }); return end
      local target
      if sub == "goto-cache" then
        local c = first_cache(inst)
        target = c and c.entity
      elseif a[3] == "echo" then
        local rec = (storage.echo_caches[inst.lair_id] or {})[player.index]
        target = rec and rec.entity
      else
        for _, rec in pairs(storage.elites) do
          if rec.inst == inst.id and rec.entity and rec.entity.valid then target = rec.entity; break end
        end
        target = target or Instance.surface(inst).find_entities_filtered({ force = cfg.force, limit = 1 })[1]
      end
      if not target then reply({ ok = false }); return end
      local pos = target.surface.find_non_colliding_position("character", { target.position.x, target.position.y + 5 }, 6, 0.5)
      reply({ ok = pos ~= nil and player.teleport(pos, target.surface), name = target.name })
    elseif sub == "cache" then
      local c, id = first_cache(inst)
      if not (player and c) then reply({ ok = false }); return end
      player.teleport(player.physical_surface.find_non_colliding_position("character", c.entity.position, 4, 0.5))
      local items = Caches.open(player, inst, c.entity)
      reply({ ok = items ~= nil, id = id, items = items or {}, satchel = Satchel.contents(player),
              again = Caches.open(player, inst, c.entity) ~= nil })
    elseif sub == "take" then
      local rec = player and (storage.echo_caches[inst.lair_id] or {})[player.index]
      if not (rec and rec.entity and rec.entity.valid) then reply({ ok = false, why = "no echo" }); return end
      player.teleport(rec.entity.surface.find_non_colliding_position("character", rec.entity.position, 4, 0.5))
      reply({ ok = Echo.take(player, inst, rec.entity), satchel = Satchel.contents(player) })
    else
      reply({ ok = false, why = "unknown sub-command" })
    end
  end, { admin = true })
end

return PopCommands
