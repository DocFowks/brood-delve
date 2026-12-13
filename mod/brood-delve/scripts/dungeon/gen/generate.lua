-- Dungeon generation orchestrator (pure). Resumable: the state is plain data (no metatables, no
-- closures), so it can live in `storage` between ticks. One step = one small unit of work (graph
-- attempt, one room shape, one cave iteration, one room's corridors...). Same input => same result,
-- whatever the number of steps per tick.
local hash = require("scripts.core.hash")
local Rng = require("scripts.core.rng")
local Layout = require("scripts.dungeon.gen.layout")
local LockKey = require("scripts.dungeon.gen.lockkey")
local Shapes = require("scripts.dungeon.gen.shapes")
local Cave = require("scripts.dungeon.gen.cave")
local Corridors = require("scripts.dungeon.gen.corridors")
local Decor = require("scripts.dungeon.gen.decor")

local Generate = {}

local SALT = { shape_pick = 1, shape = 2, doors = 3, rocks = 4 }

-- Estimated cost of each task (1 unit ~ one 32x32 pass, ~0.3 ms in lupa, ~1 ms in game). Room tasks
-- scale with the room area; band/rocks/pack run per 32x32 cell, so no task exceeds ~1.5 units.
local COST = { shape = 0.3, shape_big = 1, shape_cave = 1, cave_iter = 1, cave_keep = 1.2, doors = 0.2,
               carve = 0.3, carve_cave = 1, check = 0.1, band = 1, rocks = 0.4, pack = 1, graph = 1.5 }

--- params = { seed (u32 layout seed), tier, theme }
function Generate.start(params, cfg, force_fallback)
  return { p = params, attempt = force_fallback and cfg.attempts or 0, phase = "graph",
           tasks = {}, ti = 1, masks = {}, caves = {}, rocks = {}, cells = {},
           floor_count = 0, band_count = 0, rock_count = 0 }
end

function Generate.done(st) return st.phase == "done" end
function Generate.result(st) return st.result end

local function size_of(room, cfg) return room.size * cfg.cell end

local function plan_tasks(st, cfg)
  local g, seed = st.g, st.seed_a
  local t = {}
  for _, r in ipairs(g.rooms) do
    if not r.shape then
      local weights = r.size > 1 and cfg.shapes.big or cfg.shapes[r.role] or cfg.shapes.generic
      local list = {}
      for _, name in ipairs({ "rect", "ellipse", "cave" }) do
        if weights[name] then list[#list + 1] = { name = name, w = weights[name] } end
      end
      r.shape = Rng.new(hash.combine(seed, r.id, SALT.shape_pick)):weighted(list, "w").name
    end
    t[#t + 1] = { "shape", r.id }
    if r.shape == "cave" then
      for _ = 1, cfg.cave.iterations do t[#t + 1] = { "cave_iter", r.id } end
      t[#t + 1] = { "cave_keep", r.id }
    end
  end
  t[#t + 1] = { "doors" }
  for _, r in ipairs(g.rooms) do t[#t + 1] = { "carve", r.id } end
  t[#t + 1] = { "check" }
  for _, r in ipairs(g.rooms) do
    for ci = 1, #r.cells do t[#t + 1] = { "band", r.id, ci } end
  end
  for _, r in ipairs(g.rooms) do
    for ci = 1, #r.cells do t[#t + 1] = { "rocks", r.id, ci } end
  end
  for _, r in ipairs(g.rooms) do
    for ci = 1, #r.cells do t[#t + 1] = { "pack", r.id, ci } end
  end
  st.tasks, st.ti = t, 1
end

local function restart(st)
  st.phase, st.g, st.tasks, st.ti = "graph", nil, {}, 1
  st.masks, st.caves, st.rocks, st.cells, st.doors = {}, {}, {}, {}, nil
  st.floor_count, st.band_count, st.rock_count, st.failed = 0, 0, 0, nil
end

local function runs_of(mask, S, y, x0, test)
  local out, open = {}, nil
  for x = x0, x0 + 31 do
    local hit = test(mask[y * S + x + 1])
    if hit and not open then open = x - x0 end
    if not hit and open then out[#out + 1] = open; out[#out + 1] = x - x0 - 1; open = nil end
  end
  if open then out[#out + 1] = open; out[#out + 1] = 31 end
  return out
end

local function is_floor_v(v) return v == 1 end
local function is_band_v(v) return v >= 2 end

local TASKS = {}

function TASKS.shape(st, cfg, id)
  local r, S = st.g.rooms[id], size_of(st.g.rooms[id], cfg)
  local rng = Rng.new(hash.combine(st.seed_a, id, SALT.shape))
  if r.shape == "cave" then
    st.caves[id] = Cave.init(S, rng, cfg)
  else
    st.masks[id] = Shapes.fill(r.shape, S, rng, cfg, r.role == "antechamber")
  end
end

function TASKS.cave_iter(st, cfg, id)
  st.caves[id] = Cave.iterate(st.caves[id], size_of(st.g.rooms[id], cfg), cfg)
end

function TASKS.cave_keep(st, cfg, id)
  st.masks[id] = Cave.keep_central(st.caves[id], size_of(st.g.rooms[id], cfg), cfg)
  st.caves[id] = nil
end

function TASKS.doors(st, cfg)
  -- params.corridor = { width_min, width_max } overrides the config (lair affix wide_tunnels)
  local c = cfg
  if st.p.corridor then
    c = setmetatable({ corridor = setmetatable(st.p.corridor, { __index = cfg.corridor }) }, { __index = cfg })
  end
  st.doors = Corridors.doors(st.g, Rng.new(hash.combine(st.seed_a, SALT.doors)), c)
  if st.p.corridor then setmetatable(st.p.corridor, nil) end
end

function TASKS.carve(st, cfg, id)
  local r, S = st.g.rooms[id], size_of(st.g.rooms[id], cfg)
  local points = {}
  for i, e in ipairs(st.g.edges) do
    if e.a == id or e.b == id then
      local p, vertical = Corridors.carve(st.masks[id], S, r.x, r.y, st.doors[i], cfg)
      points[#points + 1] = { p[1], p[2], vertical }
    end
  end
  if r.shape == "cave" then
    if not Corridors.connect(st.masks[id], S, points) then st.failed = "room " .. id .. " not connected" end
  else
    -- convex rooms (rect, ellipse) hold a floor block around their center: a 3-wide tunnel from each
    -- door to the center joins them without the flood-fill check
    for _, p in ipairs(points) do Shapes.tunnel(st.masks[id], S, p[1], p[2], S / 2, S / 2, 3, p[3]) end
  end
end

function TASKS.check(st, cfg)
  if st.failed then return restart(st) end
  if not st.g.fallback then
    local ok, why = LockKey.check(st.g)
    if not ok then st.failed = why; return restart(st) end
  end
end

-- local tile window of one cell of a room
local function cell_window(r, ci, C)
  local c = r.cells[ci]
  local x0, y0 = (c[1] - r.x) * C, (c[2] - r.y) * C
  return x0, y0, x0 + C - 1, y0 + C - 1
end

function TASKS.band(st, cfg, id, ci)
  local r = st.g.rooms[id]
  local x0, y0, x1, y1 = cell_window(r, ci, cfg.cell)
  Decor.band(st.masks[id], size_of(r, cfg), cfg.band.width, x0, y0, x1, y1)
end

function TASKS.rocks(st, cfg, id, ci)
  local r = st.g.rooms[id]
  local x0, y0, x1, y1 = cell_window(r, ci, cfg.cell)
  st.rocks[id] = st.rocks[id] or {}
  local theme = cfg.themes[st.p.theme] or cfg.themes.fungal_warren
  st.rocks[id][ci] = Decor.rocks(st.masks[id], size_of(r, cfg),
    Rng.new(hash.combine(st.seed_a, id, ci, SALT.rocks)), cfg, theme.rocks, x0, y0, x1, y1)
end

function TASKS.pack(st, cfg, id, ci)
  local r, C = st.g.rooms[id], cfg.cell
  local S, mask = size_of(r, cfg), st.masks[id]
  do
    local c = r.cells[ci]
    local lx0, ly0 = (c[1] - r.x) * C, (c[2] - r.y) * C
    local cell = { room = id, rows = {}, band = {}, rocks = {} }
    for ly = 0, C - 1 do
      local fr = runs_of(mask, S, ly0 + ly, lx0, is_floor_v)
      local br = runs_of(mask, S, ly0 + ly, lx0, is_band_v)
      cell.rows[ly + 1], cell.band[ly + 1] = fr, br
      for i = 1, #fr, 2 do st.floor_count = st.floor_count + fr[i + 1] - fr[i] + 1 end
      for i = 1, #br, 2 do st.band_count = st.band_count + br[i + 1] - br[i] + 1 end
    end
    for _, rk in ipairs(st.rocks[id][ci]) do
      cell.rocks[#cell.rocks + 1] = { rk[1] - lx0, rk[2] - ly0, rk[3] }
      st.rock_count = st.rock_count + 1
    end
    -- per-cell hash, so the layout digest is a cheap fold over cells
    local h = hash.string(c[1] .. ":" .. c[2])
    for ly = 1, C do
      local fr, br = cell.rows[ly], cell.band[ly]
      h = hash.mix(h, #fr * 64 + #br)
      for _, v in ipairs(fr) do h = hash.mix(h, v) end
      for _, v in ipairs(br) do h = hash.mix(h, v) end
    end
    for _, rk in ipairs(cell.rocks) do h = hash.mix(h, rk[2] * C + rk[1]) end
    cell.hash = h
    st.cells[c[1] .. ":" .. c[2]] = cell
  end
  if ci == #r.cells then st.masks[id], st.rocks[id] = nil, nil end
end

local function finish(st, cfg)
  local g, C = st.g, cfg.cell
  local ante = g.rooms[g.start]
  local cx, cy = ante.x * C + C / 2, ante.y * C + C / 2
  local rooms = {}
  for i, r in ipairs(g.rooms) do
    rooms[i] = { id = r.id, x = r.x, y = r.y, size = r.size, cells = r.cells, role = r.role, shape = r.shape,
                 depth = r.depth, critical = r.critical }
  end
  st.result = {
    cell = C, seed = st.p.seed, tier = st.p.tier, theme = st.p.theme, attempts = st.attempt, fallback = g.fallback or false,
    grid_w = g.grid_w, grid_h = g.grid_h, rooms = rooms, edges = g.edges, path = g.path,
    start = g.start, boss = g.boss, lock = g.lock, key = g.key, doors = st.doors,
    cells = st.cells, floor_count = st.floor_count, band_count = st.band_count, rock_count = st.rock_count,
    start_tile = { cx + cfg.spawn_offset[1], cy + cfg.spawn_offset[2] },
    portal = { cx + cfg.portal_offset[1], cy + cfg.portal_offset[2] },
  }
  st.phase = "done"
  st.g, st.tasks, st.masks, st.caves, st.rocks, st.cells, st.doors = nil, nil, nil, nil, nil, nil, nil
end

--- Performs one unit of work. Returns its cost (1 per 32x32 room area processed, 1 for graph steps).
function Generate.step(st, cfg)
  if st.phase == "done" then return 0 end
  if st.phase == "graph" then
    st.attempt = st.attempt + 1
    if st.attempt > cfg.attempts then
      st.g = Layout.fallback(st.p.tier, cfg)
      st.seed_a = hash.combine(st.p.seed, 0xFA11)
    else
      st.seed_a = hash.combine(st.p.seed, st.attempt)
      st.g = Layout.build(Rng.new(st.seed_a), st.p.tier, cfg)
      if not st.g then return 1 end
    end
    plan_tasks(st, cfg)
    st.phase = "tasks"
    return 1
  end
  local cost = Generate.next_cost(st)
  local task = st.tasks[st.ti]
  st.ti = st.ti + 1
  TASKS[task[1]](st, cfg, task[2], task[3])
  if st.phase == "tasks" and st.ti > #st.tasks then finish(st, cfg) end
  return cost
end

--- Estimated cost (units) of the next step, for per-tick budgets.
function Generate.next_cost(st)
  if st.phase == "done" then return 0 end
  if st.phase == "graph" then return COST.graph end
  local task = st.tasks[st.ti]
  local room = task[2] and st.g.rooms[task[2]]
  local kind = task[1]
  if kind == "band" or kind == "rocks" or kind == "pack" then return COST[kind] end -- per cell
  if kind == "shape" and room.shape == "cave" then kind = "shape_cave"
  elseif kind == "shape" and room.size > 1 then return COST.shape_big
  elseif kind == "carve" and room.shape == "cave" then kind = "carve_cave" end
  return (COST[kind] or 1) * (room and room.size * room.size or 1)
end

--- Rough progress in [0, 1].
function Generate.progress(st)
  if st.phase == "done" then return 1 end
  if st.phase == "graph" then return 0 end
  return (st.ti - 1) / math.max(1, #st.tasks)
end

function Generate.run(params, cfg)
  local st = Generate.start(params, cfg)
  while not Generate.done(st) do Generate.step(st, cfg) end
  return st.result
end

function Generate.fallback(params, cfg)
  local st = Generate.start(params, cfg, true)
  while not Generate.done(st) do Generate.step(st, cfg) end
  return st.result
end

--- Stable u32 digest of the tiles and rocks (determinism checks between runs and servers).
function Generate.digest(r)
  local keys = {}
  for k in pairs(r.cells) do keys[#keys + 1] = k end
  table.sort(keys)
  local h, names = 0, {} -- rock names are few: hash each once (thousands of rocks at high tiers)
  for _, k in ipairs(keys) do
    local cell = r.cells[k]
    h = hash.mix(h, cell.hash)
    for _, rk in ipairs(cell.rocks) do
      local n = names[rk[3]]
      if not n then n = hash.string(rk[3]); names[rk[3]] = n end
      h = hash.mix(h, n)
    end
  end
  return hash.combine(h, r.floor_count, r.band_count, r.rock_count)
end

function Generate.is_floor(r, gx, gy)
  local C = r.cell
  local cx, cy = math.floor(gx / C), math.floor(gy / C)
  local cell = r.cells[cx .. ":" .. cy]
  if not cell then return false end
  local runs, lx = cell.rows[gy - cy * C + 1], gx - cx * C
  for i = 1, #runs, 2 do
    if lx >= runs[i] and lx <= runs[i + 1] then return true end
  end
  return false
end

return Generate
