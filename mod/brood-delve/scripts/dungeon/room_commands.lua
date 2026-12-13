-- /bd-dev-m6: room archetypes and lair affixes, for tools/factorio_rcon.py (admin, JSON replies).
--   room <role>=<archetype>[,...] | clear     archetypes forced for the next instances (dev override)
--   affixes <id>[,...] | none | clear          lair affixes forced for the next instances
--   info <inst>                                affixes, archetype of each room, features found on the surface
--   room_state <inst> <room>                   population state of a room (waves, doors)
--   goto <inst> <room> [x y]                   first player to the room center (or grid tile x y)
--   preview <lair>                             affixes of the lair's next run
--   preview_gui <lair>                         opens the lair preview for the first player
--   reveal <inst>                              unchart the dungeon, then the Cartographer reveal (player force)
--   wreck <inst>                               position and contents of the first salvageable wreck
--   tile <inst> <x> <y>                        tile name at a grid tile
--   spot <inst> <room> tile|entity <name>      world position of the first such tile / entity in the room
--   open <inst> <room>                         first player opens the room's first cache (teleported next to it)
local dcfg = require("prototypes.config.dungeon")
local rcfg = require("prototypes.config.rooms")
local Instance = require("scripts.dungeon.instance")
local Materialize = require("scripts.dungeon.materialize")
local Rooms = require("scripts.dungeon.rooms")
local Registry = require("scripts.lair.registry")
local Caches = require("scripts.dungeon.caches")
local Powers = require("scripts.rpg.powers")
local Preview = require("scripts.gui.lair_preview")

local RoomCommands = {}

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function area(inst, room)
  local C = dcfg.cell
  local x0, y0 = (inst.ox + room.x) * C, (inst.oy + room.y) * C
  return { { x0, y0 }, { x0 + room.size * C, y0 + room.size * C } }
end

local NAMES = { "land-mine", "bd-chitin-wall", "huge-rock", "crude-oil", "market", "bd-hive-door",
  "iron-ore", "copper-ore", "coal", "stone", "dead-tree-desert", "dry-tree", "bd-ichor-vent", "bd-hive-ore" }

local function info(inst)
  local surface = Instance.surface(inst)
  local rooms = {}
  for _, room in ipairs(inst.layout.rooms) do
    local a = area(inst, room)
    local found = {}
    for _, n in ipairs(NAMES) do
      local c = surface.count_entities_filtered({ area = a, name = n })
      if c > 0 then found[n] = c end
    end
    local wrecks = surface.count_entities_filtered({ area = a, type = "container", force = "neutral" })
    if wrecks > 0 then found.wrecks = wrecks end
    local tiles = {}
    for _, t in ipairs({ rcfg.archetypes.acid_lake.deep, rcfg.archetypes.acid_lake.ford }) do
      local c = surface.count_tiles_filtered({ area = a, name = t })
      if c > 0 then tiles[t] = c end
    end
    local r = inst.pop and inst.pop.rooms[room.id]
    local kinds = {}
    for _, sp in ipairs(r and r.plan.spawns or {}) do kinds[sp.kind] = (kinds[sp.kind] or 0) + 1 end
    rooms[#rooms + 1] = { kinds = kinds, id = room.id, role = room.role, shape = room.shape, archetype = inst.archetypes[room.id],
      entities = found, tiles = tiles, spawns = r and #r.plan.spawns or 0, caches = r and #r.plan.caches or 0,
      cache_kind = r and r.plan.caches[1] and r.plan.caches[1].kind or nil, budget = r and r.plan.budget or 0,
      waves = r and r.plan.spawns[#r.plan.spawns] and r.plan.spawns[#r.plan.spawns].wave or nil }
  end
  local bounty, hoarder = 0, 0
  for _, r in pairs(inst.pop and inst.pop.rooms or {}) do
    for _, s in ipairs(r.plan.spawns) do
      if s.bounty then bounty = bounty + 1 end
      if s.affix == "hoarder" then hoarder = hoarder + 1 end
    end
  end
  local door_w = 99
  for _, d in ipairs(inst.layout.doors or {}) do door_w = math.min(door_w, d.w) end
  return { door_w = door_w, id = inst.id, tier = inst.tier, theme = inst.theme, affixes = inst.affixes, reward_mult = inst.reward_mult,
    xp_mult = inst.xp_mult, collapse_in = inst.collapse_tick and (inst.collapse_tick - game.tick) or nil,
    daytime = surface.daytime, rooms = rooms, bounty = bounty, hoarder = hoarder,
    secret_cells = table_size(inst.secret_cells or {}) }
end

local function split(s)
  local out = {}
  for w in string.gmatch(s or "", "[^,]+") do out[#out + 1] = w end
  return out
end

function RoomCommands.register(cmds)
  cmds:register("bd-dev-m6", function(ctx)
    local a = args(ctx.parameter)
    local sub = a[1]
    local reply = function(t) ctx.reply(helpers.table_to_json(t)) end
    storage.dev = storage.dev or {}
    if sub == "room" then
      if a[2] == "clear" or not a[2] then storage.dev.archetypes = nil
      else
        local t = storage.dev.archetypes or {}
        for _, pair in ipairs(split(a[2])) do
          local role, arch = pair:match("^(%w+)=([%w_]+)$")
          if role and rcfg.archetypes[arch] then t[role] = arch end
        end
        storage.dev.archetypes = t
      end
      reply({ archetypes = storage.dev.archetypes or {} }); return
    elseif sub == "affixes" then
      if a[2] == "clear" or not a[2] then storage.dev.affixes = nil
      elseif a[2] == "none" then storage.dev.affixes = {}
      else storage.dev.affixes = split(a[2]) end
      reply({ affixes = storage.dev.affixes }); return
    elseif sub == "preview" then
      local lair = Registry.get(tonumber(a[2] or ""))
      if not lair then reply({ ok = false }); return end
      reply({ affixes = Rooms.roll_affixes(lair, (lair.run_count or 0) + 1, lair.tier) }); return
    elseif sub == "preview_gui" then
      local lair = Registry.get(tonumber(a[2] or ""))
      local player = game.connected_players[1]
      if not (lair and player) then reply({ ok = false }); return end
      Preview.open(player, lair)
      local f = player.gui.screen.bd_lair_preview
      local icons = f and f.children[1].bd_lair_affixes
      local n = 0
      for _, c in ipairs(icons and icons.children or {}) do if c.type == "sprite" then n = n + 1 end end
      reply({ ok = f ~= nil, icons = n }); return
    end
    local inst = Instance.get(tonumber(a[2] or ""))
    if not (inst and inst.archetypes and inst.state ~= "generating") then reply({ ok = false, why = "no ready instance" }); return end
    local player = game.connected_players[1]
    if sub == "info" then reply(info(inst))
    elseif sub == "reveal" then
      local surface, force = game.get_surface(inst.surface_index), game.forces.player
      local m = dcfg.surface.margin_chunks
      for cy = 0, inst.hc - 1 do
        for cx = 0, inst.wc - 1 do force.unchart_chunk({ inst.ox - m + cx, inst.oy - m + cy }, surface) end
      end
      Powers.reveal(force, surface, inst)
      reply({ ok = true })
    elseif sub == "wreck" then
      local surface = game.get_surface(inst.surface_index)
      for _, e in ipairs(surface.find_entities_filtered({ type = "container" })) do
        local w = e.unit_number and storage.wrecks[e.unit_number]
        if w and w.inst == inst.id then
          local n = 0
          for _, it in ipairs(e.get_inventory(defines.inventory.chest).get_contents()) do n = n + it.count end
          reply({ ok = true, x = e.position.x, y = e.position.y, unit = e.unit_number, count = n }); return
        end
      end
      reply({ ok = false })
    elseif sub == "room_state" then
      local id = tonumber(a[3] or "")
      local r = inst.pop.rooms[id]
      local rt = inst.rooms_rt[id] or {}
      if not r then reply({ ok = false }); return end
      local doors = 0
      for _, e in ipairs(rt.doors or {}) do if e.valid then doors = doors + 1 end end
      reply({ state = r.state, wave = r.wave, next = r.next, alive = r.alive, total = #r.plan.spawns, doors = doors,
              sealed = rt.doors ~= nil, waiting = r.waiting })
    elseif sub == "goto" then
      local room = inst.layout.rooms[tonumber(a[3] or "")]
      if not (room and player) then reply({ ok = false }); return end
      local C = dcfg.cell
      local gx = tonumber(a[4] or "") or math.floor(room.x * C + room.size * C / 2)
      local gy = tonumber(a[5] or "") or math.floor(room.y * C + room.size * C / 2)
      local surface = Instance.surface(inst)
      local w = Materialize.world(inst, gx, gy)
      local pos = a[4] and w or surface.find_non_colliding_position("character", w, 12, 0.5)
      reply({ ok = pos ~= nil and player.teleport(pos, surface), x = pos and pos.x, y = pos and pos.y })
    elseif sub == "spot" then
      local room = inst.layout.rooms[tonumber(a[3] or "")]
      if not room then reply({ ok = false }); return end
      local surface = Instance.surface(inst)
      local ar = area(inst, room)
      local pos
      if a[4] == "tile" then
        local t = surface.find_tiles_filtered({ area = ar, name = a[5], limit = 200 })
        local pick = t[math.max(1, math.floor(#t / 2))]
        pos = pick and { x = pick.position.x + 0.5, y = pick.position.y + 0.5 }
      else
        local e = surface.find_entities_filtered({ area = ar, name = a[5], limit = 1 })[1]
        pos = e and e.position
      end
      reply({ ok = pos ~= nil, x = pos and pos.x, y = pos and pos.y })
    elseif sub == "open" then
      local r = inst.pop.rooms[tonumber(a[3] or "")]
      local c = r and r.plan.caches[1]
      local rec = c and inst.caches[c.id]
      if not (rec and player) then reply({ ok = false }); return end
      local surface = Instance.surface(inst)
      local pos = surface.find_non_colliding_position("character", rec.entity.position, 4, 0.5)
      player.teleport(pos, surface)
      local before = player.get_item_count("coin")
      local items = Caches.open(player, inst, rec.entity)
      reply({ ok = items ~= nil, kind = c.kind, items = items, coins = player.get_item_count("coin") - before })
    elseif sub == "tile" then
      local w = Materialize.world(inst, tonumber(a[3]), tonumber(a[4]))
      reply({ name = Instance.surface(inst).get_tile(w.x, w.y).name })
    else
      reply({ ok = false, why = "unknown subcommand" })
    end
  end)
end

return RoomCommands
