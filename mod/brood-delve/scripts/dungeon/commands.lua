-- Dungeon console commands. `json` variants are machine-readable (tools/factorio_rcon.py).
local dcfg = require("prototypes.config.dungeon")
local hash = require("scripts.core.hash")
local Registry = require("scripts.lair.registry")
local Instance = require("scripts.dungeon.instance")
local Materialize = require("scripts.dungeon.materialize")
local Generate = require("scripts.dungeon.gen.generate")
local Validate = require("scripts.dungeon.gen.validate")

local DungeonCommands = {}

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function nearest_lair(player)
  local best, bd
  local pos = player.physical_position
  for _, l in pairs(storage.lairs) do
    if l.state ~= "removed" and l.surface_index == player.physical_surface_index then
      local d = (l.position.x - pos.x) ^ 2 + (l.position.y - pos.y) ^ 2
      if not bd or d < bd then best, bd = l, d end
    end
  end
  return best
end

local function summary(inst)
  local l = inst.layout
  return {
    id = inst.id, lair = inst.lair_id, run = inst.run_n, tier = inst.tier, theme = inst.theme,
    state = inst.state, phase = inst.phase, surface = inst.surface_name, progress = Instance.progress(inst),
    digest = inst.digest, rooms = l and #l.rooms or nil, floor = l and l.floor_count or nil,
    band = l and l.band_count or nil, rocks = l and l.rock_count or nil, fallback = l and l.fallback or nil,
    empty_since = inst.empty_since, created_tick = inst.created_tick, ready_tick = inst.ready_tick,
  }
end

--- Exact in-game check of a materialized instance against its plan.
local function check(inst)
  local surface = Instance.surface(inst)
  if not (surface and inst.state ~= "generating") then return { ok = false, why = "not ready" } end
  local theme = dcfg.themes[inst.theme]
  local names, set = {}, {}
  for _, n in ipairs(theme.floor) do if not set[n] then set[n] = true; names[#names + 1] = n end end
  if not set[theme.edge] then set[theme.edge] = true; names[#names + 1] = theme.edge end
  local area = Materialize.area(inst)
  local total = surface.count_tiles_filtered({ area = area })
  local walk = surface.count_tiles_filtered({ area = area, name = names })
  local out = surface.count_tiles_filtered({ area = area, name = "out-of-map" })
  local lab = surface.count_tiles_filtered({ area = area, name = { "lab-white" } })
  -- every planned floor tile is a theme tile (sampled exactly: all of them)
  local wrong = 0
  for k, cell in pairs(inst.layout.cells) do
    local cx, cy = k:match("^(%-?%d+):(%-?%d+)$")
    cx, cy = tonumber(cx), tonumber(cy)
    for ly = 1, 32 do
      local runs = cell.rows[ly]
      for i = 1, #runs, 2 do
        for x = runs[i], runs[i + 1] do
          local p = Materialize.world(inst, cx * 32 + x, cy * 32 + ly - 1)
          if not set[surface.get_tile(p.x, p.y).name] then wrong = wrong + 1 end
        end
      end
    end
  end
  local rock_names = {}
  for _, r in ipairs(theme.rocks) do rock_names[#rock_names + 1] = r.name end
  local rocks = surface.count_entities_filtered({ name = rock_names })
  local solid = 0
  for _, e in pairs(surface.find_entities_filtered({ name = rock_names })) do
    if not e.destructible and not e.minable_flag then solid = solid + 1 end
  end
  local decoratives = #surface.find_decoratives_filtered({ area = area })
  local fx = 0
  for _, o in pairs(rendering.get_all_objects(script.mod_name)) do
    if o.valid and o.type == "animation" and o.surface.index == surface.index then fx = fx + 1 end
  end
  local portals = surface.count_entities_filtered({ name = "bd-exit-portal" })
  local expected_walk = inst.layout.floor_count + inst.layout.band_count
  local r = {
    total = total, expected_total = inst.wc * inst.hc * 1024, walk = walk, expected_walk = expected_walk,
    out_of_map = out, lab = lab, wrong_floor = wrong, rocks = rocks, expected_rocks = inst.layout.rock_count,
    portals = portals, digest = inst.digest, indestructible_rocks = solid, decoratives = decoratives, fx = fx,
  }
  r.ok = total == r.expected_total and walk == expected_walk and out == total - walk and wrong == 0
    and solid == r.expected_rocks and rocks >= solid and portals == 1
  return r
end

function DungeonCommands.register(cmds)
  cmds:register("bd-enter", function(ctx)
    if not ctx.player then ctx.reply({ "bd.command-player-only" }); return end
    local a = args(ctx.parameter)
    local lair = a[1] and Registry.get(tonumber(a[1])) or nearest_lair(ctx.player)
    if not lair then ctx.reply({ "bd.lair-unknown", tostring(a[1]) }); return end
    Instance.enter(ctx.player, lair)
  end, { admin = true })

  cmds:register("bd-exit", function(ctx)
    if not ctx.player then ctx.reply({ "bd.command-player-only" }); return end
    Instance.exit(ctx.player)
  end)

  cmds:register("bd-instances", function(ctx)
    local a = args(ctx.parameter)
    local list, ids = {}, {}
    for id in pairs(storage.instances) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do list[#list + 1] = summary(storage.instances[id]) end
    if a[1] == "json" then
      ctx.reply(helpers.table_to_json({ instances = list, stats = storage.instance_stats, tick = game.tick,
        max = settings.global["bd-max-instances"].value }))
      return
    end
    if #list == 0 then ctx.reply({ "bd.instances-none" }); return end
    for _, s in ipairs(list) do
      ctx.reply({ "bd.instances-row", tostring(s.id), tostring(s.lair), tostring(s.run), s.state,
        tostring(math.floor(s.progress * 100)), tostring(s.rooms or "-") })
    end
  end, { admin = true })

  -- /bd-gen-stats <seeds> [tier] : pure generation inside the game (compare digests with tools/simulate_dungeons.py)
  cmds:register("bd-gen-stats", function(ctx)
    local a = args(ctx.parameter)
    local n, tier = tonumber(a[1] or "20") or 20, tonumber(a[2] or "5") or 5
    local valid, fallback, rooms, floor, acc = 0, 0, 0, 0, 0
    for seed = 1, n do
      local r = Generate.run({ seed = seed * 7919 + tier, tier = tier, theme = "fungal_warren" }, dcfg)
      if Validate.result(r, dcfg) then valid = valid + 1 end
      if r.fallback then fallback = fallback + 1 end
      rooms, floor = rooms + #r.rooms, floor + r.floor_count
      acc = hash.combine(acc, Generate.digest(r))
    end
    ctx.reply(helpers.table_to_json({ seeds = n, tier = tier, valid = valid, fallback = fallback,
      rooms_avg = rooms / n, floor_avg = floor / n, digest = acc }))
  end, { admin = true })

  -- /bd-dev-setting <name> <value> : runtime-global settings can only be written by the owning mod
  cmds:register("bd-dev-setting", function(ctx)
    local a = args(ctx.parameter)
    local current = a[1] and a[1]:sub(1, 3) == "bd-" and settings.global[a[1]]
    if not (current and a[2]) then ctx.reply(helpers.table_to_json({ ok = false })); return end
    local value = a[2]
    if type(current.value) == "number" then value = tonumber(value)
    elseif type(current.value) == "boolean" then value = value == "true" end
    settings.global[a[1]] = { value = value }
    ctx.reply(helpers.table_to_json({ ok = true, value = settings.global[a[1]].value }))
  end, { admin = true })

  -- Capture helpers driving the first connected player (tools/factorio_rcon.py capture-dungeon).
  cmds:register("bd-dev-enter", function(ctx)
    local player = game.connected_players[1]
    local lair = Registry.get(tonumber(args(ctx.parameter)[1] or ""))
    if not (player and lair) then ctx.reply({ "bd.lair-unknown", tostring(ctx.parameter) }); return end
    local can, why = Instance.can_enter(player, lair)
    local inst
    if can then inst, why = Instance.enter(player, lair) end
    ctx.reply(helpers.table_to_json({ ok = inst ~= nil, id = inst and inst.id, why = why,
      controller = player.controller_type }))
  end, { admin = true })

  cmds:register("bd-dev-exit", function(ctx)
    local player = game.connected_players[1]
    ctx.reply(helpers.table_to_json({ ok = player ~= nil and Instance.exit(player) or false }))
  end, { admin = true })

  -- /bd-dev-dshot <file> <zoom> [gui] : screenshot centered on the first connected player
  cmds:register("bd-dev-dshot", function(ctx)
    local a = args(ctx.parameter)
    local player = game.connected_players[1]
    if not player then return end
    game.take_screenshot({ player = player, by_player = player, surface = player.physical_surface,
      position = player.physical_position, resolution = { 1280, 800 }, zoom = tonumber(a[2] or "1") or 1,
      path = a[1], show_gui = a[3] == "gui", show_entity_info = true })
  end, { admin = true })

  -- /bd-dev-instance create <lair_id> | expire <id> | check <id> | delete <id>
  cmds:register("bd-dev-instance", function(ctx)
    local a = args(ctx.parameter)
    local sub, id = a[1], tonumber(a[2] or "")
    if sub == "create" then
      local lair = Registry.get(id)
      if not lair then ctx.reply({ "bd.lair-unknown", tostring(a[2]) }); return end
      local inst, why = Instance.create(lair)
      ctx.reply(helpers.table_to_json(inst and { ok = true, id = inst.id, run = inst.run_n } or { ok = false, why = why }))
      return
    end
    local inst = Instance.get(id)
    if not inst then ctx.reply(helpers.table_to_json({ ok = false, why = "unknown instance" })); return end
    if sub == "expire" then
      if inst.state == "ready" then inst.state = "empty" end
      inst.empty_since = -1e9
      ctx.reply(helpers.table_to_json({ ok = true }))
    elseif sub == "check" then
      ctx.reply(helpers.table_to_json(check(inst)))
    elseif sub == "delete" then
      Instance.delete(inst)
      ctx.reply(helpers.table_to_json({ ok = true }))
    else
      ctx.reply({ "bd.dev-instance-usage" })
    end
  end, { admin = true })
end

return DungeonCommands
