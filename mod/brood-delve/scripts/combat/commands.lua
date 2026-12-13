-- /bd-dev-weapons: signature weapons W1, for tools/factorio_rcon.py (admin, JSON replies).
--   give [player]                          the four guns and their ammo to a player (default 1)
--   shooter <x> <y> [surface]              a character without player on the player force: { id }
--   spawn <name> <n> <x> <y> [surface]     n hive entities (bd-brood force) around x,y: { units }
--   elite <base> <affix> <x> <y> [surface] one elite "bd-<base>-elite" with an affix record (shielded: shield): { unit }
--   tile <name> <x> <y> <r> [surface]      tiles of that name in a square of half side r
--   fire <weapon> <shooter> <unit> [n]     n synthetic trigger events (chimera | arc | shard) from the shooter on the unit
--   fire_all <weapon> <shooter> <n> <u1,u2,...>  the same in one tick on several units: { fired, queue }
--   glaive <shooter> <x> <y>               a real outgoing glaive from the shooter toward x,y
--   shoot <weapon> <shooter> <unit|off>    real fire: gun + ammo in the shooter, shooting_state at the unit
--   move <shooter> <x> <y>                 teleports the shooter
--   inspect <unit>                         health, shield, shards, chimera state
--   ammo <shooter>                         glaives held by the shooter (ammo + main inventory)
--   give_ammo <shooter> <weapon> <n>       ammo into the shooter's ammo inventory
--   stats | reset                          weapon statistics (reset also clears every per-target state)
--   resist                                 resistances of the adaptation units and their variants
--   clear <x> <y> <r> [surface]            destroys the hive entities and shooters in the area
local cfg = require("prototypes.config.weapons")
local pcfg = require("prototypes.config.population")
local acfg = require("prototypes.config.adaptation")
local Weapons = require("scripts.combat.weapons")
local Spawn = require("scripts.dungeon.spawn")

local M = {}

local KEYS = { chimera = "chimera", arc = "arc", shard = "shard", glaive = "glaive" }

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function dev()
  storage.weapons.dev = storage.weapons.dev or { shooters = {}, next = 0, units = {} }
  storage.weapons.dev.units = storage.weapons.dev.units or {}
  return storage.weapons.dev
end

local function surface_of(a) return game.surfaces[tonumber(a or "") or a or 1] or game.surfaces[1] end

-- units spawned by this command (game.get_entity_by_unit_number does not find units)
local function unit(n)
  local e = dev().units[tonumber(n or "") or -1]
  if e and e.valid then return e end
end

local function shooter(id) local e = dev().shooters[tonumber(id or "") or -1]; return e and e.valid and e or nil end

function M.register(cmds)
  cmds:register("bd-dev-weapons", function(ctx)
    local a = args(ctx.parameter)
    local sub = a[1]
    local reply = function(t) ctx.reply(helpers.table_to_json(t)) end
    local s = storage.weapons
    if not s then reply({ ok = false, why = "no storage.weapons" }); return end
    if sub == "give" then
      local p = game.get_player(tonumber(a[2] or "") or 1)
      if not (p and p.character) then reply({ ok = false, why = "no character" }); return end
      for key in pairs(KEYS) do
        local w = cfg[key]
        p.insert({ name = w.gun, count = 1 })
        p.insert({ name = w.ammo, count = 50 })
      end
      reply({ ok = true })
    elseif sub == "shooter" then
      local surface = surface_of(a[4])
      local pos = surface.find_non_colliding_position("character", { tonumber(a[2]), tonumber(a[3]) }, 10, 0.5)
      local c = pos and surface.create_entity({ name = "character", position = pos, force = "player" })
      if not c then reply({ ok = false }); return end
      local d = dev()
      d.next = d.next + 1
      d.shooters[d.next] = c
      reply({ ok = true, id = d.next, x = c.position.x, y = c.position.y })
    elseif sub == "spawn" then
      local surface, force = surface_of(a[6]), Spawn.force() and game.forces[pcfg.force]
      local units = {}
      for i = 1, tonumber(a[3]) or 1 do
        local pos = surface.find_non_colliding_position(a[2], { tonumber(a[4]) + (i % 3), tonumber(a[5]) + math.floor(i / 3) }, 8, 0.5)
        local e = pos and surface.create_entity({ name = a[2], position = pos, force = force })
        if e then
          if e.commandable then e.commandable.set_command({ type = defines.command.stop, distraction = defines.distraction.none }) end
          e.disabled_by_script = true
          units[#units + 1] = e.unit_number
          dev().units[e.unit_number] = e
        end
      end
      reply({ ok = #units > 0, units = units })
    elseif sub == "elite" then
      local surface, force = surface_of(a[6]), Spawn.force() and game.forces[pcfg.force]
      local name = "bd-" .. a[2] .. "-elite"
      local pos = surface.find_non_colliding_position(name, { tonumber(a[4]), tonumber(a[5]) }, 8, 0.5)
      local e = pos and surface.create_entity({ name = name, position = pos, force = force })
      if not e then reply({ ok = false }); return end
      e.disabled_by_script = true
      dev().units[e.unit_number] = e
      local rec = { affix = a[3], entity = e, key = "dev" }
      if a[3] == "shielded" then rec.shield = e.max_health * pcfg.elite.affixes.shielded.shield_hp_mult end
      storage.elites[e.unit_number] = rec
      reply({ ok = true, unit = e.unit_number, health = e.health, shield = rec.shield or 0 })
    elseif sub == "tile" then
      local surface, r = surface_of(a[6]), tonumber(a[5]) or 1
      local x, y, tiles = tonumber(a[3]), tonumber(a[4]), {}
      for dx = -r, r do for dy = -r, r do tiles[#tiles + 1] = { name = a[2], position = { x + dx, y + dy } } end end
      surface.set_tiles(tiles)
      reply({ ok = true, n = #tiles })
    elseif sub == "fire" then
      local key, c, target = KEYS[a[2]], shooter(a[3]), unit(a[4])
      if not (key and key ~= "glaive" and c and target) then reply({ ok = false }); return end
      local id = cfg[key].effect
      for _ = 1, tonumber(a[5]) or 1 do
        if target.valid then
          Weapons.on_script_trigger_effect({ effect_id = id, cause_entity = c, source_entity = c, target_entity = target,
            surface_index = target.surface_index, target_position = target.position, tick = game.tick })
        end
      end
      reply({ ok = true, alive = target.valid, health = target.valid and target.health or 0 })
    elseif sub == "fire_all" then
      local key, c = KEYS[a[2]], shooter(a[3])
      if not (key and key ~= "glaive" and c) then reply({ ok = false }); return end
      local id, n = cfg[key].effect, 0
      for un in string.gmatch(a[5] or "", "[^,]+") do
        local target = unit(un)
        for _ = 1, tonumber(a[4]) or 1 do
          if target and target.valid then
            Weapons.on_script_trigger_effect({ effect_id = id, cause_entity = c, source_entity = c, target_entity = target,
              surface_index = target.surface_index, target_position = target.position, tick = game.tick })
            n = n + 1
          end
        end
      end
      reply({ ok = true, fired = n, queue = #s.shatter_queue })
    elseif sub == "glaive" then
      local c = shooter(a[2])
      if not c then reply({ ok = false }); return end
      local to = { x = tonumber(a[3]), y = tonumber(a[4]) }
      local p = c.surface.create_entity({ name = cfg.glaive.out_projectile, position = c.position, source = c, cause = c,
        force = c.force, target = to, speed = cfg.glaive.out_speed, max_range = cfg.glaive.range })
      -- what the ammo's source effect does when a gun fires it
      Weapons.on_script_trigger_effect({ effect_id = cfg.glaive.throw_effect, cause_entity = c, source_entity = c,
        source_position = c.position, target_position = to, surface_index = c.surface_index, tick = game.tick })
      reply({ ok = p ~= nil })
    elseif sub == "shoot" then
      local key, c = KEYS[a[2]], shooter(a[3])
      if not (key and c) then reply({ ok = false }); return end
      if a[4] == "off" then c.shooting_state = { state = defines.shooting.not_shooting }; reply({ ok = true }); return end
      local target = unit(a[4])
      if not target then reply({ ok = false }); return end
      c.get_inventory(defines.inventory.character_guns).clear()
      c.get_inventory(defines.inventory.character_ammo).clear()
      c.get_inventory(defines.inventory.character_guns).insert({ name = cfg[key].gun, count = 1 })
      c.get_inventory(defines.inventory.character_ammo).insert({ name = cfg[key].ammo, count = 50 })
      c.selected_gun_index = 1
      -- a character without a player only fires at enemies on its own (shooting_selected does nothing)
      c.shooting_state = { state = defines.shooting.shooting_enemies, position = target.position }
      reply({ ok = true })
    elseif sub == "move" then
      local c = shooter(a[2])
      reply({ ok = c ~= nil and c.teleport({ tonumber(a[3]), tonumber(a[4]) }) })
    elseif sub == "inspect" then
      local un = tonumber(a[2])
      local e = dev().units[un]
      local rec = storage.elites[un]
      local sh = s.shards[un]
      reply({ ok = e ~= nil, alive = e ~= nil and e.valid, health = e and e.valid and e.health or 0,
        shield = rec and rec.shield or 0, shards = sh and sh.n or 0, queued = sh and sh.queued or false,
        chimera = s.chimera[un], ammo = nil })
    elseif sub == "ammo" then
      local c = shooter(a[2])
      if not c then reply({ ok = false }); return end
      local n = c.get_inventory(defines.inventory.character_ammo).get_item_count(cfg.glaive.ammo)
        + c.get_inventory(defines.inventory.character_main).get_item_count(cfg.glaive.ammo)
      reply({ ok = true, glaives = n })
    elseif sub == "give_ammo" then
      local c = shooter(a[2])
      if not c then reply({ ok = false }); return end
      reply({ ok = true, n = c.get_inventory(defines.inventory.character_ammo).insert({ name = cfg[KEYS[a[3]]].ammo, count = tonumber(a[4]) or 1 }) })
    elseif sub == "stats" then
      reply({ ok = true, stats = s.stats, arcs = table_size(s.arcs), queue = #s.shatter_queue,
        shards = table_size(s.shards), chimera = table_size(s.chimera) })
    elseif sub == "reset" then
      for un in pairs(s.shards) do
        local rec = s.shards[un]
        if rec.render and rec.render.valid then rec.render.destroy() end
      end
      s.chimera, s.shards, s.shatter_queue, s.arcs, s.glaives, s.stats = {}, {}, {}, {}, {}, {}
      reply({ ok = true })
    elseif sub == "resist" then
      local out = {}
      local function dump(name)
        local p = prototypes.entity[name]
        if p then out[name] = p.resistances or {} end
      end
      for _, u in ipairs(acfg.units) do
        dump(u); dump("bd-" .. u .. "-elite")
        for _, t in ipairs(acfg.types) do dump("bd-" .. u .. "-adapt-" .. t) end
      end
      reply({ ok = true, resist = out })
    elseif sub == "clear" then
      local surface, r = surface_of(a[5]), tonumber(a[4]) or 20
      local n = 0
      for _, e in ipairs(surface.find_entities_filtered({ position = { tonumber(a[2]), tonumber(a[3]) }, radius = r,
        force = { pcfg.force, "player" }, type = { "unit", "turret", "unit-spawner", "character" } })) do
        if not e.player then
          if e.unit_number then storage.elites[e.unit_number] = nil end
          e.destroy(); n = n + 1
        end
      end
      for id, c in pairs(dev().shooters) do if not c.valid then dev().shooters[id] = nil end end
      for un, e in pairs(dev().units) do if not e.valid then dev().units[un] = nil end end
      reply({ ok = true, removed = n })
    else
      reply({ ok = false, why = "unknown sub " .. tostring(sub) })
    end
  end, { admin = true })
end

return M
