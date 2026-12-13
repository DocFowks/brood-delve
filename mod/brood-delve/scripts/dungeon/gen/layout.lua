-- Room graph on a grid of chunk-aligned cells (pure, no Factorio API).
-- Output graph: { rooms, edges, path, start, boss, lock, key, grid_w, grid_h }
--   room = { id, x, y (top-left cell), size (1|2), cells = {{x,y},...}, critical, role, depth, shape? }
--   edge = { a, b, ax, ay, bx, by, lock } (a/b room ids, ax..by the two adjacent cells it crosses)
local LockKey = require("scripts.dungeon.gen.lockkey")

local Layout = {}
local DIRS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

local function key(x, y) return x .. ":" .. y end

local function new_builder(G)
  local b = { G = G, occ = {}, rooms = {}, edges = {} }
  function b.free(x, y) return x >= 0 and y >= 0 and x < G and y < G and not b.occ[key(x, y)] end
  function b.add_room(x, y, critical)
    local id = #b.rooms + 1
    b.rooms[id] = { id = id, x = x, y = y, size = 1, cells = { { x, y } }, critical = critical, role = "generic" }
    b.occ[key(x, y)] = id
    return id
  end
  function b.link(a, bb, ax, ay, bx, by)
    b.edges[#b.edges + 1] = { a = a, b = bb, ax = ax, ay = ay, bx = bx, by = by, lock = false }
  end
  return b
end

local function path_length(tier, cfg, rng)
  local L = cfg.path.base + math.floor(tier * cfg.path.per_tier)
  if rng then L = L + rng:int(-cfg.path.jitter, cfg.path.jitter) end
  return math.max(2, math.min(L, cfg.grid_max - 1))
end

local function grow_boss(b, rng, boss)
  local r = b.rooms[boss]
  local x, y = r.x, r.y
  local cands = {}
  for _, o in ipairs({ { 0, 0 }, { -1, 0 }, { 0, -1 }, { -1, -1 } }) do
    local bx, by = x + o[1], y + o[2]
    local ok = true
    for dy = 0, 1 do
      for dx = 0, 1 do
        local cx, cy = bx + dx, by + dy
        if not (cx == x and cy == y) and not b.free(cx, cy) then ok = false end
      end
    end
    if ok then cands[#cands + 1] = { bx, by } end
  end
  if #cands == 0 then return end
  local o = rng:pick(cands)
  r.x, r.y, r.size, r.cells = o[1], o[2], 2, {}
  for dy = 0, 1 do
    for dx = 0, 1 do
      r.cells[#r.cells + 1] = { o[1] + dx, o[2] + dy }
      b.occ[key(o[1] + dx, o[2] + dy)] = boss
    end
  end
end

local function add_branches(b, rng, tier, cfg, boss)
  local count = cfg.branches.base + math.floor(tier / cfg.branches.per_tiers)
  for _ = 1, count do
    local anchors = {}
    for _, r in ipairs(b.rooms) do
      if r.critical and r.id ~= boss and r.size == 1 then
        for _, d in ipairs(DIRS) do
          if b.free(r.x + d[1], r.y + d[2]) then anchors[#anchors + 1] = r.id; break end
        end
      end
    end
    if #anchors == 0 then return end
    local from = b.rooms[rng:pick(anchors)]
    local x, y, prev = from.x, from.y, from.id
    for _ = 1, rng:int(1, cfg.branches.depth_max) do
      local opts = {}
      for _, d in ipairs(DIRS) do if b.free(x + d[1], y + d[2]) then opts[#opts + 1] = d end end
      if #opts == 0 then break end
      local d = rng:pick(opts)
      local id = b.add_room(x + d[1], y + d[2], false)
      b.link(prev, id, x, y, x + d[1], y + d[2])
      x, y, prev = x + d[1], y + d[2], id
    end
  end
end

local function add_loops(b, rng, tier, cfg, side, boss)
  local k = math.floor(tier / cfg.loops.per_tiers)
  local required = tier >= cfg.loops.min_from_tier
  if required then k = math.max(k, 1) end
  if k == 0 then return true end
  local linked = {}
  for _, e in ipairs(b.edges) do
    linked[math.min(e.a, e.b) .. "-" .. math.max(e.a, e.b)] = true
  end
  local cands = {}
  for _, r in ipairs(b.rooms) do
    for _, c in ipairs(r.cells) do
      for _, d in ipairs({ { 1, 0 }, { 0, 1 } }) do
        local other = b.occ[key(c[1] + d[1], c[2] + d[2])]
        if other and other ~= r.id and r.id ~= boss and other ~= boss and side[r.id] == side[other] then
          local pk = math.min(r.id, other) .. "-" .. math.max(r.id, other)
          if not linked[pk] then
            linked[pk] = true
            cands[#cands + 1] = { r.id, other, c[1], c[2], c[1] + d[1], c[2] + d[2] }
          end
        end
      end
    end
  end
  if #cands == 0 then return not required end
  rng:shuffle(cands)
  for i = 1, math.min(k, #cands) do
    local c = cands[i]
    b.link(c[1], c[2], c[3], c[4], c[5], c[6])
  end
  return true
end

local function depths(rooms, edges, start)
  local adj = {}
  for i = 1, #rooms do adj[i] = {} end
  for _, e in ipairs(edges) do
    adj[e.a][#adj[e.a] + 1] = e.b
    adj[e.b][#adj[e.b] + 1] = e.a
  end
  rooms[start].depth = 0
  local q, i = { start }, 1
  while q[i] do
    local r = q[i]
    for _, n in ipairs(adj[r]) do
      if rooms[n].depth == nil then rooms[n].depth = rooms[r].depth + 1; q[#q + 1] = n end
    end
    i = i + 1
  end
  return adj
end

local function assign_roles(g, adj)
  for id, r in ipairs(g.rooms) do
    if id == g.start then r.role = "antechamber"
    elseif id == g.boss then r.role = "boss"
    elseif id == g.key then r.role = "key"
    elseif #adj[id] == 1 then r.role = "treasure"
    else r.role = "generic" end
  end
end

local function normalize(g)
  local mx, my = math.huge, math.huge
  local Mx, My = -math.huge, -math.huge
  for _, r in ipairs(g.rooms) do
    for _, c in ipairs(r.cells) do
      mx, my = math.min(mx, c[1]), math.min(my, c[2])
      Mx, My = math.max(Mx, c[1]), math.max(My, c[2])
    end
  end
  for _, r in ipairs(g.rooms) do
    r.x, r.y = r.x - mx, r.y - my
    for _, c in ipairs(r.cells) do c[1], c[2] = c[1] - mx, c[2] - my end
  end
  for _, e in ipairs(g.edges) do
    e.ax, e.ay, e.bx, e.by = e.ax - mx, e.ay - my, e.bx - mx, e.by - my
  end
  g.grid_w, g.grid_h = Mx - mx + 1, My - my + 1
end

--- Builds a room graph, or returns nil, reason (the caller retries with another seed).
function Layout.build(rng, tier, cfg)
  local b = new_builder(cfg.grid_max)
  local L = path_length(tier, cfg, rng)
  local mid = math.floor(cfg.grid_max / 2)
  local start = b.add_room(mid, mid, true)
  local path = { start }
  local x, y = mid, mid
  for _ = 1, L do
    local opts = {}
    for _, d in ipairs(DIRS) do if b.free(x + d[1], y + d[2]) then opts[#opts + 1] = d end end
    if #opts == 0 then return nil, "walk_stuck" end
    local d = rng:pick(opts)
    local id = b.add_room(x + d[1], y + d[2], true)
    b.link(path[#path], id, x, y, x + d[1], y + d[2])
    path[#path + 1] = id
    x, y = x + d[1], y + d[2]
  end
  local boss = path[#path]
  if cfg.boss_big then grow_boss(b, rng, boss) end
  add_branches(b, rng, tier, cfg, boss)

  local g = { rooms = b.rooms, edges = b.edges, path = path, start = start, boss = boss }
  local lock, keyroom, side = LockKey.choose(g, rng)
  g.lock, g.key = lock, keyroom
  if lock then g.edges[lock].lock = true end
  if not add_loops(b, rng, tier, cfg, side or {}, boss) then return nil, "no_loop" end
  g.edges = b.edges

  local adj = depths(g.rooms, g.edges, start)
  for _, r in ipairs(g.rooms) do if r.depth == nil then return nil, "disconnected" end end
  assign_roles(g, adj)
  normalize(g)
  return g
end

--- Guaranteed layout: a straight line of rooms, no lock, no loop.
function Layout.fallback(tier, cfg)
  local b = new_builder(cfg.grid_max)
  local L = path_length(tier, cfg, nil)
  local path = { b.add_room(0, 0, true) }
  for i = 1, L do
    local id = b.add_room(i, 0, true)
    b.link(path[#path], id, i - 1, 0, i, 0)
    path[#path + 1] = id
  end
  local g = { rooms = b.rooms, edges = b.edges, path = path, start = path[1], boss = path[#path], fallback = true }
  local adj = depths(g.rooms, g.edges, g.start)
  assign_roles(g, adj)
  for _, r in ipairs(g.rooms) do r.shape = "rect" end
  normalize(g)
  return g
end

return Layout
