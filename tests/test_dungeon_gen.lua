local T = require("lib.t")
local Rng = require("scripts.core.rng")
local cfg = require("prototypes.config.dungeon")
local Layout = require("scripts.dungeon.gen.layout")
local LockKey = require("scripts.dungeon.gen.lockkey")
local Shapes = require("scripts.dungeon.gen.shapes")
local Cave = require("scripts.dungeon.gen.cave")
local Validate = require("scripts.dungeon.gen.validate")
local Generate = require("scripts.dungeon.gen.generate")

-- helpers ---------------------------------------------------------------------------
local function build(seed, tier)
  for attempt = 0, 20 do
    local g = Layout.build(Rng.new(seed * 31 + attempt), tier, cfg)
    if g then return g end
  end
  error("no layout for seed " .. seed)
end

local function adjacency(g, skip_edge)
  local adj = {}
  for i = 1, #g.rooms do adj[i] = {} end
  for i, e in ipairs(g.edges) do
    if i ~= skip_edge then
      adj[e.a][#adj[e.a] + 1] = e.b
      adj[e.b][#adj[e.b] + 1] = e.a
    end
  end
  return adj
end

local function reach(g, skip_edge)
  local adj, seen, q = adjacency(g, skip_edge), { [g.start] = true }, { g.start }
  local i = 1
  while q[i] do
    for _, n in ipairs(adj[q[i]]) do
      if not seen[n] then seen[n] = true; q[#q + 1] = n end
    end
    i = i + 1
  end
  return seen
end

local function count(mask, v)
  local n = 0
  for i = 1, #mask do if mask[i] == v then n = n + 1 end end
  return n
end

-- layout ----------------------------------------------------------------------------
T.suite("dungeon_layout")

T.it("critical path length follows the tier formula", function()
  for _, tier in ipairs({ 1, 3, 5, 10 }) do
    local L = cfg.path.base + math.floor(tier * cfg.path.per_tier)
    for seed = 1, 20 do
      local g = build(seed, tier)
      local edges = #g.path - 1
      T.truthy(edges >= L - cfg.path.jitter and edges <= L + cfg.path.jitter,
        "tier " .. tier .. " seed " .. seed .. " path edges " .. edges)
    end
  end
end)

T.it("rooms never share a cell and stay inside the grid", function()
  for seed = 1, 30 do
    local g = build(seed, 8)
    local used = {}
    for _, r in ipairs(g.rooms) do
      for _, c in ipairs(r.cells) do
        local k = c[1] .. ":" .. c[2]
        T.truthy(not used[k], "cell " .. k .. " reused")
        used[k] = true
        T.truthy(c[1] >= 0 and c[2] >= 0 and c[1] < g.grid_w and c[2] < g.grid_h, "cell outside grid " .. k)
      end
    end
    T.truthy(g.grid_w <= cfg.grid_max and g.grid_h <= cfg.grid_max, "grid too large")
  end
end)

T.it("every edge links two adjacent cells of its rooms", function()
  for seed = 1, 30 do
    local g = build(seed, 6)
    for _, e in ipairs(g.edges) do
      local d = math.abs(e.ax - e.bx) + math.abs(e.ay - e.by)
      T.eq(d, 1, "edge cells not adjacent")
      local function owns(room, x, y)
        for _, c in ipairs(g.rooms[room].cells) do if c[1] == x and c[2] == y then return true end end
      end
      T.truthy(owns(e.a, e.ax, e.ay) and owns(e.b, e.bx, e.by), "edge cell not owned by its room")
    end
  end
end)

T.it("roles: one antechamber at start, boss at the path end, dead ends are treasure or key", function()
  for seed = 1, 30 do
    local g = build(seed, 5)
    T.eq(g.rooms[g.start].role, "antechamber")
    T.eq(g.rooms[g.boss].role, "boss")
    T.eq(g.path[#g.path], g.boss)
    local deg = {}
    for _, e in ipairs(g.edges) do deg[e.a] = (deg[e.a] or 0) + 1; deg[e.b] = (deg[e.b] or 0) + 1 end
    for id, r in ipairs(g.rooms) do
      if deg[id] == 1 and id ~= g.start and id ~= g.boss then
        T.truthy(r.role == "treasure" or r.role == "key", "dead end role " .. r.role)
      end
    end
  end
end)

T.it("all rooms are reachable from the antechamber", function()
  for seed = 1, 30 do
    local g = build(seed, 9)
    local seen = reach(g)
    for id in ipairs(g.rooms) do T.truthy(seen[id], "room " .. id .. " unreachable") end
  end
end)

T.it("branches never hang off the boss", function()
  for seed = 1, 40 do
    local g = build(seed, 10)
    for _, e in ipairs(g.edges) do
      if e.a == g.boss or e.b == g.boss then
        local other = e.a == g.boss and e.b or e.a
        T.truthy(g.rooms[other].critical, "boss linked to a non-critical room")
      end
    end
  end
end)

T.it("at least one loop from tier 3", function()
  for seed = 1, 30 do
    local g = build(seed, 3)
    T.truthy(#g.edges >= #g.rooms, "tier 3 seed " .. seed .. ": no loop (" .. #g.edges .. " edges, " .. #g.rooms .. " rooms)")
  end
end)

T.it("same seed gives the same layout", function()
  local a, b = Layout.build(Rng.new(99), 7, cfg), Layout.build(Rng.new(99), 7, cfg)
  T.truthy(a and b)
  T.eq(#a.rooms, #b.rooms)
  for i, r in ipairs(a.rooms) do
    T.eq(r.cells[1][1], b.rooms[i].cells[1][1]); T.eq(r.cells[1][2], b.rooms[i].cells[1][2]); T.eq(r.role, b.rooms[i].role)
  end
end)

-- lock & key ------------------------------------------------------------------------
T.suite("dungeon_lockkey")

T.it("lock is a bridge to the boss and the key is reachable without it", function()
  local locked = 0
  for seed = 1, 60 do
    local g = build(seed, 6)
    if g.lock then
      locked = locked + 1
      local seen = reach(g, g.lock)
      T.truthy(not seen[g.boss], "seed " .. seed .. ": boss reachable around the lock")
      T.truthy(seen[g.key], "seed " .. seed .. ": key behind the lock")
      T.truthy(g.key ~= g.start, "key in the antechamber")
      T.truthy(g.edges[g.lock].lock, "lock flag missing")
      local ok, why = LockKey.check(g)
      T.truthy(ok, why)
    end
  end
  T.truthy(locked >= 55, "too few locked layouts: " .. locked)
end)

T.it("check detects a key placed behind the lock", function()
  for seed = 1, 20 do
    local g = build(seed, 6)
    if g.lock then
      g.key = g.boss
      local ok = LockKey.check(g)
      T.truthy(not ok, "bad key not detected")
      return
    end
  end
  error("no locked layout")
end)

-- shapes ----------------------------------------------------------------------------
T.suite("dungeon_shapes")

T.it("rect and ellipse fill a centered blob inside the margin", function()
  for seed = 1, 20 do
    for _, shape in ipairs({ "rect", "ellipse" }) do
      local S = 32
      local mask = Shapes.fill(shape, S, Rng.new(seed), cfg, false)
      T.eq(#mask, S * S)
      local n = count(mask, 1)
      T.truthy(n >= cfg.room.min_size * cfg.room.min_size * 0.7, shape .. " too small: " .. n)
      for i = 0, S - 1 do -- outer ring of margin_min tiles stays empty
        for m = 0, cfg.room.margin_min - 1 do
          T.eq(mask[m * S + i + 1], 0); T.eq(mask[(S - 1 - m) * S + i + 1], 0)
          T.eq(mask[i * S + m + 1], 0); T.eq(mask[i * S + (S - 1 - m) + 1], 0)
        end
      end
      local c = (S / 2) * S + S / 2 + 1
      T.eq(mask[c], 1, shape .. " center not floor")
    end
  end
end)

T.it("antechamber rect is large enough", function()
  local S = 32
  for seed = 1, 20 do
    local mask = Shapes.fill("rect", S, Rng.new(seed), cfg, true)
    local minx, maxx = S, -1
    for y = 0, S - 1 do for x = 0, S - 1 do
      if mask[y * S + x + 1] == 1 then minx = math.min(minx, x); maxx = math.max(maxx, x) end
    end end
    T.truthy(maxx - minx + 1 >= cfg.room.antechamber_min, "antechamber width " .. (maxx - minx + 1))
  end
end)

T.it("cave keeps a single connected region containing the center", function()
  for seed = 1, 20 do
    local S = 32
    local grid = Cave.init(S, Rng.new(seed), cfg)
    for _ = 1, cfg.cave.iterations do grid = Cave.iterate(grid, S, cfg) end
    local mask = Cave.keep_central(grid, S, cfg)
    T.eq(#mask, S * S)
    local c = (S / 2) * S + S / 2 + 1
    T.eq(mask[c], 1, "center not floor")
    -- single 4-connected region
    local seen, q, n = { [c] = true }, { c }, 1
    local i = 1
    while q[i] do
      local p = q[i] - 1
      local x, y = p % S, math.floor(p / S)
      for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
        local nx, ny = x + d[1], y + d[2]
        if nx >= 0 and ny >= 0 and nx < S and ny < S then
          local k = ny * S + nx + 1
          if mask[k] == 1 and not seen[k] then seen[k] = true; q[#q + 1] = k; n = n + 1 end
        end
      end
      i = i + 1
    end
    T.eq(n, count(mask, 1), "cave has islands")
  end
end)

-- validate --------------------------------------------------------------------------
T.suite("dungeon_validate")

T.it("passable requires a full 3x3 floor block", function()
  local S = 8
  local mask = {}
  for i = 1, S * S do mask[i] = 0 end
  for y = 2, 4 do for x = 1, 6 do mask[y * S + x + 1] = 1 end end -- 3-high strip
  T.truthy(Validate.passable(mask, S, 3, 3))
  T.truthy(not Validate.passable(mask, S, 3, 2))
  T.truthy(not Validate.passable(mask, S, 1, 3), "edge of strip")
end)

T.it("points_connected detects a gap narrower than 3", function()
  local S = 16
  local mask = {}
  for i = 1, S * S do mask[i] = 0 end
  for y = 5, 9 do for x = 1, 14 do mask[y * S + x + 1] = 1 end end
  T.truthy(Validate.points_connected(mask, S, { { 2, 7 }, { 13, 7 } }))
  for y = 5, 9 do if y ~= 7 then mask[y * S + 8 + 1] = 0 end end -- 1-wide neck
  T.truthy(not Validate.points_connected(mask, S, { { 2, 7 }, { 13, 7 } }))
end)

-- generate --------------------------------------------------------------------------
T.suite("dungeon_generate")

local function params(seed, tier, theme)
  return { seed = seed, tier = tier, theme = theme or "fungal_warren" }
end

T.it("produces a valid layout for many seeds and tiers", function()
  for _, tier in ipairs({ 1, 4, 10 }) do
    for seed = 1, 15 do
      local r = Generate.run(params(seed, tier), cfg)
      local ok, why = Validate.result(r, cfg)
      T.truthy(ok, "tier " .. tier .. " seed " .. seed .. ": " .. tostring(why))
      T.truthy(r.floor_count >= cfg.validate.min_tiles, "too few tiles")
    end
  end
end)

T.it("step-by-step and one-shot runs give the same digest", function()
  for seed = 1, 5 do
    local a = Generate.run(params(seed, 6), cfg)
    local st = Generate.start(params(seed, 6), cfg)
    local steps = 0
    while not Generate.done(st) do Generate.step(st, cfg); steps = steps + 1 end
    T.truthy(steps > 5, "too few steps: " .. steps)
    T.eq(Generate.digest(Generate.result(st)), Generate.digest(a))
  end
end)

T.it("state survives a copy between steps (storage round trip)", function()
  local function deepcopy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = deepcopy(v) end
    T.truthy(getmetatable(t) == nil, "metatable in state")
    return o
  end
  local st = Generate.start(params(7, 5), cfg)
  while not Generate.done(st) do Generate.step(st, cfg); st = deepcopy(st) end
  T.eq(Generate.digest(Generate.result(st)), Generate.digest(Generate.run(params(7, 5), cfg)))
end)

T.it("different seeds give different layouts", function()
  local d = {}
  for seed = 1, 10 do d[Generate.digest(Generate.run(params(seed, 5), cfg))] = true end
  local n = 0
  for _ in pairs(d) do n = n + 1 end
  T.truthy(n >= 9, "only " .. n .. " distinct layouts")
end)

T.it("start tile and portal are floor of the antechamber cell", function()
  for seed = 1, 10 do
    local r = Generate.run(params(seed, 3), cfg)
    T.truthy(Generate.is_floor(r, r.start_tile[1], r.start_tile[2]), "start not floor")
    T.truthy(Generate.is_floor(r, r.portal[1], r.portal[2]), "portal not floor")
  end
end)

T.it("fallback layout is valid", function()
  local r = Generate.fallback(params(5, 10), cfg)
  local ok, why = Validate.result(r, cfg)
  T.truthy(ok, why)
  T.truthy(r.fallback)
end)

T.it("rocks stand on edge tiles only, away from floor", function()
  local r = Generate.run(params(11, 6), cfg)
  local n = 0
  for key, cell in pairs(r.cells) do
    for _, rock in ipairs(cell.rocks) do
      n = n + 1
      local cx, cy = key:match("^(%-?%d+):(%-?%d+)$")
      local gx, gy = tonumber(cx) * cfg.cell + rock[1], tonumber(cy) * cfg.cell + rock[2]
      for dy = -1, 1 do for dx = -1, 1 do
        T.truthy(not Generate.is_floor(r, gx + dx, gy + dy), "rock touches floor at " .. gx .. "," .. gy)
      end end
    end
  end
  T.truthy(n > 0, "no rocks")
end)
