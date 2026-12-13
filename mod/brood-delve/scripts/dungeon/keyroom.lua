-- Key room of the critical path (M6b): a hive door closes the lock corridor until the key room's puzzle
-- is solved. lock_chamber: a hive lock reads glyph signals from the circuit network (a constant
-- combinator waits in the room's cache), or the player dials the code by hand (each wrong try calls an
-- ambush); clues = glyphs drawn on the floor, Decipher reveals values. power_gate: a socket opens the door
-- once it holds enough energy; every enemy killed in the room feeds it.
-- inst.puzzle = { room, kind = lock|socket, codes, stage, solved, entity, need, bar, hinted, doors }
local hash = require("scripts.core.hash")
local Sound = require("scripts.core.sound")
local pcfg = require("prototypes.config.puzzles")
local rcfg = require("prototypes.config.rooms")
local popcfg = require("prototypes.config.population")
local P = require("scripts.dungeon.gen.puzzles")
local A = require("scripts.dungeon.gen.archetypes")
local Population = require("scripts.dungeon.gen.population")
local Materialize = require("scripts.dungeon.materialize")
local Spawn = require("scripts.dungeon.spawn")
local Rooms = require("scripts.dungeon.rooms")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")

local Keyroom = {}

local K = 4096
local DIAL = "bd_lock_dial"

local center = Rooms.room_center

local function seed_of(inst) return hash.combine(inst.run_seed, "puzzle") end

--- Doors on the lock corridor (both ends), placed when the dungeon is built.
local function close_lock(inst)
  local lock = inst.layout.lock
  if not lock or inst.puzzle.doors then return end
  local e = inst.layout.edges[lock]
  local rows = {}
  for _, id in ipairs({ e.a, e.b }) do
    for _, d in ipairs(A.door_rows(inst.layout, id, rcfg.door.inset)) do
      if d.edge == lock then rows[#rows + 1] = d.tiles end
    end
  end
  inst.puzzle.doors = Rooms.place_doors(inst, rows)
end

local function materialize(inst, surface, room, arch)
  if arch ~= "lock_chamber" and arch ~= "power_gate" then return end
  local x, y, set = center(inst, room)
  local pos = Materialize.world(inst, x, y)
  local pz = { room = room.id, stage = 1, solved = false, hinted = {} }
  inst.puzzle = pz
  if arch == "lock_chamber" then
    pz.kind = "lock"
    pz.codes = P.lock_codes(pcfg, seed_of(inst), inst.tier)
    local e = surface.create_entity({ name = pcfg.lock.entity, position = pos, force = "neutral" })
    e.destructible, e.minable_flag = false, false
    pz.entity = e
    -- clues: every code's glyphs, away from the lock
    local floor = {}
    local m = pcfg.lock.glyph.margin
    for k in pairs(set) do
      local ky = math.floor(k / K)
      local kx = k - ky * K
      if (kx - x) ^ 2 + (ky - y) ^ 2 > m * m then floor[k] = true end
    end
    for i, code in ipairs(pz.codes) do
      for _, mk in ipairs(P.glyph_marks(pcfg, code, floor, seed_of(inst) + i)) do
        rendering.draw_sprite({ sprite = "virtual-signal/" .. mk.signal, surface = surface,
          target = Materialize.world(inst, mk.x, mk.y), x_scale = pcfg.lock.glyph.scale, y_scale = pcfg.lock.glyph.scale,
          render_layer = "floor", tint = i == 1 and { 1, 1, 1, 0.85 } or { 1, 0.6, 0.6, 0.85 } })
      end
    end
  else
    pz.kind = "socket"
    pz.need = P.socket_mj(pcfg, inst.tier) * 1e6
    local e = surface.create_entity({ name = pcfg.socket.entity, position = pos, force = "player" })
    e.destructible, e.minable_flag = false, false
    e.electric_buffer_size = pz.need
    e.energy = 0
    pz.entity = e
    local b = pcfg.socket.bar
    rendering.draw_rectangle({ color = b.back, filled = true, surface = surface,
      left_top = { pos.x - b.width / 2, pos.y - 2.2 }, right_bottom = { pos.x + b.width / 2, pos.y - 1.9 } })
    pz.bar = rendering.draw_rectangle({ color = b.color, filled = true, surface = surface,
      left_top = { pos.x - b.width / 2, pos.y - 2.2 }, right_bottom = { pos.x - b.width / 2, pos.y - 1.9 } })
  end
  close_lock(inst)
end

local function solve(inst)
  local pz = inst.puzzle
  pz.solved = true
  for _, d in ipairs(pz.doors or {}) do if d.valid then d.destroy() end end
  local surface = game.get_surface(inst.surface_index)
  for _, player in pairs(game.connected_players) do
    if player.physical_surface_index == inst.surface_index then
      player.print({ "bd.puzzle-solved" })
      Sound.player(player, "puzzle_solved")
      if player.gui.screen[DIAL] then player.gui.screen[DIAL].destroy() end
    end
  end
  if pz.entity and pz.entity.valid and surface then
    surface.create_entity({ name = "medium-explosion", position = pz.entity.position })
  end
end

local function advance(inst)
  local pz = inst.puzzle
  if pz.stage < #pz.codes then
    pz.stage = pz.stage + 1
    for _, player in pairs(game.connected_players) do
      if player.physical_surface_index == inst.surface_index then player.print({ "bd.puzzle-next-code" }) end
    end
  else
    solve(inst)
  end
end
Keyroom.advance = advance

local function read_signals(e)
  local out = {}
  for i = 1, pcfg.lock.glyphs do
    local name = ("%s%02d"):format(pcfg.lock.signal_prefix, i)
    local v = e.get_signal({ type = "virtual", name = name }, defines.wire_connector_id.circuit_red,
      defines.wire_connector_id.circuit_green)
    if v and v ~= 0 then out[name] = v end
  end
  return out
end
Keyroom.read_signals = read_signals

local function hint(inst, player)
  local pz = inst.puzzle
  local rank = (Profile.peek(player.index) and Apply.stats(Profile.get(player.index)).val.decipher) or 0
  if rank <= 0 or pz.hinted[player.index] == pz.stage then return end
  pz.hinted[player.index] = pz.stage
  local parts = { "" }
  for _, s in ipairs(P.decipher(pcfg, pz.codes[pz.stage], rank)) do
    parts[#parts + 1] = "[virtual-signal=" .. s.signal .. "]=" .. s.value .. "  "
  end
  rendering.draw_text({ text = parts, surface = pz.entity.surface, target = { entity = pz.entity, offset = { 0, -3 } },
    color = { 0.7, 1, 0.8 }, scale = 1.3, alignment = "center", players = { player }, use_rich_text = true,
    time_to_live = 3600 })
end

local function tick(inst, surface, phase)
  local pz = inst.puzzle
  if not pz or pz.solved or not (pz.entity and pz.entity.valid) then return end
  if pz.kind == "lock" then
    if phase % pcfg.lock.poll ~= 0 then return end
    if pz.entity.get_circuit_network(defines.wire_connector_id.circuit_red)
      or pz.entity.get_circuit_network(defines.wire_connector_id.circuit_green) then
      if P.matches(pz.codes[pz.stage], read_signals(pz.entity)) then advance(inst) end
    end
    for _, player in pairs(game.connected_players) do
      local c = player.character
      if c and player.physical_surface_index == inst.surface_index and Spawn.room_at(inst, c.position) == pz.room then
        hint(inst, player)
      end
    end
  else
    local e = pz.entity
    local b = pcfg.socket.bar
    local frac = math.min(1, e.energy / pz.need)
    local pos = e.position
    pz.bar.right_bottom = { pos.x - b.width / 2 + b.width * frac, pos.y - 1.9 }
    if frac >= 1 then solve(inst) end
  end
end

local function died(inst, entity)
  local pz = inst.puzzle
  if not pz or pz.solved or pz.kind ~= "socket" or not (pz.entity and pz.entity.valid) then return end
  if entity.force.name ~= popcfg.force or not entity.max_health then return end
  local e = pz.entity
  -- shrine boon hive_battery: every kill in the dungeon recharges a share of the socket
  local share = 0
  for _, player in pairs(game.connected_players) do
    local p = player.physical_surface_index == inst.surface_index and Profile.peek(player.index)
    if p then share = math.max(share, Apply.stats(p).val.socket_kill or 0) end
  end
  local add = share * pz.need
  if Spawn.room_at(inst, entity.position) == pz.room then add = add + P.kill_joules(pcfg, entity.max_health) end
  if add > 0 then e.energy = math.min(pz.need, e.energy + add) end
end

-- Manual dial (opening the lock) ----------------------------------------------------------------

function Keyroom.open_dial(player, inst)
  local pz = inst.puzzle
  if player.gui.screen[DIAL] then player.gui.screen[DIAL].destroy() end
  local frame = player.gui.screen.add({ type = "frame", name = DIAL, direction = "vertical", caption = { "bd.lock-dial-title" },
    tags = { inst = inst.id } })
  frame.auto_center = true
  frame.add({ type = "label", caption = { "bd.lock-dial-help", pz.stage, #pz.codes } }).style.single_line = false
  local t = frame.add({ type = "table", name = "glyphs", column_count = 6 })
  for i = 1, pcfg.lock.glyphs do
    local name = ("%s%02d"):format(pcfg.lock.signal_prefix, i)
    t.add({ type = "sprite", sprite = "virtual-signal/" .. name })
    local f = t.add({ type = "textfield", name = name, numeric = true, allow_decimal = false, allow_negative = false })
    f.style.width = 40
  end
  local flow = frame.add({ type = "flow" })
  flow.add({ type = "button", name = "bd_lock_close", caption = { "gui.close" } })
  flow.add({ type = "button", name = "bd_lock_try", caption = { "bd.lock-dial-try" }, style = "confirm_button" })
  player.opened = frame
end

local function ambush(inst, player)
  local room = inst.layout.rooms[inst.puzzle.room]
  local budget = Population.room_budget(popcfg, inst.tier, room) * pcfg.lock.ambush.budget
  local list = {}
  for _, e in ipairs(Population.roster(popcfg, inst.theme, inst.tier)) do if e.kind == "unit" then list[#list + 1] = e end end
  local surface, c = player.physical_surface, player.character
  while budget > 0 and #list > 0 do
    local e = list[math.random(#list)]
    budget = budget - e.cost
    local ang = math.random() * 2 * math.pi
    local p = surface.find_non_colliding_position(e.name, { c.position.x + math.cos(ang) * pcfg.lock.ambush.radius,
      c.position.y + math.sin(ang) * pcfg.lock.ambush.radius }, 6, 1)
    if p then
      local u = surface.create_entity({ name = e.name, position = p, force = popcfg.force })
      if u then u.commandable.set_command({ type = defines.command.attack, target = c }) end
    end
  end
end

--- Dial entry: { [signal] = value }. Returns true when right.
function Keyroom.try(player, inst, entry)
  local pz = inst.puzzle
  if not pz or pz.solved then return false end
  if P.matches(pz.codes[pz.stage], entry) then
    advance(inst)
    return true
  end
  player.print({ "bd.lock-dial-wrong" })
  if player.character then ambush(inst, player) end
  return false
end

function Keyroom.on_gui_opened(e)
  local entity = e.entity
  if not (entity and entity.valid and entity.name == pcfg.lock.entity) then return end
  local player = game.get_player(e.player_index)
  local inst = Rooms.inst_of(entity.surface_index)
  if inst and inst.puzzle and not inst.puzzle.solved then Keyroom.open_dial(player, inst) end
end

function Keyroom.on_gui_click(e)
  local el = e.element
  if not (el and el.valid) then return end
  local player = game.get_player(e.player_index)
  local frame = player.gui.screen[DIAL]
  if not frame then return end
  if el.name == "bd_lock_close" then frame.destroy()
  elseif el.name == "bd_lock_try" then
    local inst = storage.instances[frame.tags.inst]
    local entry = {}
    for _, f in ipairs(frame.glyphs.children) do
      if f.type == "textfield" and tonumber(f.text) then entry[f.name] = tonumber(f.text) end
    end
    if inst then
      if Keyroom.try(player, inst, entry) and frame.valid then frame.destroy() end
    end
  end
end

function Keyroom.on_gui_closed(e)
  if e.element and e.element.valid and e.element.name == DIAL then e.element.destroy() end
end

Rooms.hooks.materialize[#Rooms.hooks.materialize + 1] = materialize
Rooms.hooks.tick[#Rooms.hooks.tick + 1] = tick
Rooms.hooks.died[#Rooms.hooks.died + 1] = died

return Keyroom
