-- Lair console commands (admin). `/bd-lairs json` prints machine-readable stats (used by tools/factorio_rcon.py).
local cfg = require("prototypes.config.lairs")
local Registry = require("scripts.lair.registry")
local Lifecycle = require("scripts.lair.lifecycle")
local Placement = require("scripts.lair.placement")
local Preview = require("scripts.gui.lair_preview")

local LairCommands = {}

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function lair_arg(ctx, value)
  local lair = Registry.get(tonumber(value or ""))
  if not lair then ctx.reply({ "bd.lair-unknown", tostring(value) }) end
  return lair
end

local function stats()
  local s = { count = 0, by_state = {}, by_tier = {}, by_theme = {}, lairs = {},
              rejections = storage.lair_rejections, regions_evaluated = 0, regions_empty = 0 }
  s.regions = {}
  for key, v in pairs(storage.lair_by_region) do
    s.regions_evaluated = s.regions_evaluated + 1
    if v == false then s.regions_empty = s.regions_empty + 1 end
    s.regions[#s.regions + 1] = { key, type(v) == "number" and v or tostring(v) }
  end
  table.sort(s.regions, function(a, b) return a[1] < b[1] end)
  s.jobs = storage.jobs.tail - storage.jobs.head + 1
  s.tick = game.tick
  s.region_size = storage.region_size
  s.map_seed = game.surfaces[1].map_gen_settings.seed
  local ids = {}
  for id in pairs(storage.lairs) do ids[#ids + 1] = id end
  table.sort(ids)
  local spawn = game.forces.player.get_spawn_position(game.surfaces[1])
  local min_pair, min_spawn = -1, -1
  for i, id in ipairs(ids) do
    local l = storage.lairs[id]
    if l.state ~= "removed" then
      s.count = s.count + 1
      s.by_state[l.state] = (s.by_state[l.state] or 0) + 1
      local tk = tostring(l.tier)
      s.by_tier[tk] = (s.by_tier[tk] or 0) + 1
      s.by_theme[l.theme] = (s.by_theme[l.theme] or 0) + 1
      s.lairs[#s.lairs + 1] = { l.id, l.position.x, l.position.y, l.tier, l.theme, l.state, #l.guards }
      local ds = math.sqrt((l.position.x - spawn.x) ^ 2 + (l.position.y - spawn.y) ^ 2)
      if min_spawn < 0 or ds < min_spawn then min_spawn = ds end
      for j = i + 1, #ids do
        local o = storage.lairs[ids[j]]
        if o.state ~= "removed" and o.surface_index == l.surface_index then
          local d = math.sqrt((l.position.x - o.position.x) ^ 2 + (l.position.y - o.position.y) ^ 2)
          if min_pair < 0 or d < min_pair then min_pair = d end
        end
      end
    end
  end
  s.min_pair_distance, s.min_spawn_distance = min_pair, min_spawn
  return s
end

function LairCommands.register(cmds)
  cmds:register("bd-lairs", function(ctx)
    local s = stats()
    if ctx.parameter == "json" then
      ctx.reply(helpers.table_to_json(s))
    else
      ctx.reply({ "bd.lairs-summary", tostring(s.count), helpers.table_to_json(s.by_state),
        helpers.table_to_json(s.by_theme), string.format("%.0f", s.min_pair_distance) })
    end
  end, { admin = true })

  cmds:register("bd-lair-state", function(ctx)
    local a = args(ctx.parameter)
    local lair = lair_arg(ctx, a[1])
    if not lair then return end
    local ok, err = pcall(Lifecycle.set_state, lair, a[2])
    ctx.reply(ok and { "bd.done" } or tostring(err))
  end, { admin = true })

  cmds:register("bd-lair-feed", function(ctx)
    local a = args(ctx.parameter)
    local lair = lair_arg(ctx, a[1])
    if not lair then return end
    local events = Lifecycle.feed(lair, tonumber(a[2] or "") or 0)
    ctx.reply(helpers.table_to_json({ id = lair.id, tier = lair.tier, state = lair.state, events = events }))
  end, { admin = true })

  cmds:register("bd-lair-reveal", function(ctx)
    local force = ctx.player and ctx.player.force or game.forces.player
    for _, lair in pairs(storage.lairs) do
      if lair.state ~= "removed" then
        local p = lair.position
        force.chart(game.surfaces[lair.surface_index], { { p.x - 32, p.y - 32 }, { p.x + 32, p.y + 32 } })
      end
    end
    ctx.reply({ "bd.done" })
  end, { admin = true })

  cmds:register("bd-lair-tp", function(ctx)
    local lair = lair_arg(ctx, args(ctx.parameter)[1])
    if not (lair and ctx.player) then return end
    local surface = game.surfaces[lair.surface_index]
    local pos = surface.find_non_colliding_position("character", { lair.position.x, lair.position.y + 6 }, 16, 0.5)
    if pos then ctx.player.teleport(pos, surface) end
  end, { admin = true })

  cmds:register("bd-lair-spawn", function(ctx)
    local a = args(ctx.parameter)
    local tier, theme = tonumber(a[1] or ""), a[2]
    if not (ctx.player and tier and cfg.themes.defs[theme]) then
      ctx.reply({ "bd.lair-spawn-usage" }); return
    end
    local p = ctx.player.position
    local lair = Placement.try_region(ctx.player.surface, 0, 0, nil, { tier = tier, theme = theme,
      want = { x = p.x + 8, y = p.y, cx = math.floor((p.x + 8) / 32), cy = math.floor(p.y / 32), dist = 0 } })
    ctx.reply(lair and { "bd.lair-spawned", tostring(lair.id) } or { "bd.lair-spawn-failed" })
  end, { admin = true })

  -- Developer helpers used by automated verification -------------------------------
  cmds:register("bd-dev-generate", function(ctx)
    local radius = tonumber(ctx.parameter or "") or 8
    local surface = game.surfaces[1]
    surface.request_to_generate_chunks({ 0, 0 }, radius)
    surface.force_generate_chunk_requests()
    ctx.reply({ "bd.done" })
  end, { admin = true })

  cmds:register("bd-dev-chart", function(ctx)
    local r = tonumber(ctx.parameter or "") or 256
    game.forces.player.chart(game.surfaces[1], { { -r, -r }, { r, r } })
    ctx.reply({ "bd.done" })
  end, { admin = true })

  cmds:register("bd-dev-spawn-grid", function(ctx)
    local a = args(ctx.parameter)
    local n, spacing = tonumber(a[1] or "") or 10, tonumber(a[2] or "") or 64
    local side = math.ceil(math.sqrt(n))
    local surface, made = game.surfaces[1], 0
    for i = 0, n - 1 do
      local x = (i % side - side / 2) * spacing
      local y = (math.floor(i / side) - side / 2) * spacing
      local theme = cfg.themes.order[i % #cfg.themes.order + 1]
      local lair = Placement.try_region(surface, 0, 0, nil, { tier = 1 + i % 5, theme = theme,
        want = { x = x, y = y, cx = math.floor(x / 32), cy = math.floor(y / 32), dist = 0 } })
      if lair then
        Lifecycle.set_state(lair, "awake")
        made = made + 1
      end
    end
    ctx.reply(tostring(made))
  end, { admin = true })

  cmds:register("bd-dev-sleep-all", function(ctx)
    for _, lair in pairs(storage.lairs) do
      if lair.state ~= "removed" then lair.state = "dormant" end
    end
    storage.growth_pass = nil
    ctx.reply({ "bd.done" })
  end, { admin = true })

  cmds:register("bd-dev-preview", function(ctx)
    local player = game.connected_players[1]
    local lair = lair_arg(ctx, args(ctx.parameter)[1])
    if player and lair then Preview.open(player, lair) end
  end, { admin = true })

  cmds:register("bd-dev-shot", function(ctx)
    local a = args(ctx.parameter)
    local player = game.connected_players[1]
    local lair = lair_arg(ctx, a[1])
    if not (player and lair) then return end
    local surface = game.surfaces[lair.surface_index]
    local pos = surface.find_non_colliding_position("character", { lair.position.x, lair.position.y + 7 }, 16, 0.5)
    if pos then player.teleport(pos, surface) end
    game.take_screenshot({ player = player, by_player = player, surface = surface,
      position = { lair.position.x, lair.position.y + 2 }, resolution = { 1280, 800 }, zoom = 1,
      path = a[2], show_gui = a[4] == "gui", show_entity_info = true, daytime = tonumber(a[3] or "0") or 0 })
  end, { admin = true })

  cmds:register("bd-dev-tick", function(ctx) ctx.reply(tostring(game.tick)) end, { admin = true })
end

return LairCommands
