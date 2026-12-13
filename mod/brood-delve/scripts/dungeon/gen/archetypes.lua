-- Room archetypes (pure): which archetype each room plays in this run, and its features (lake, traps,
-- wrecks, ores...) in layout tile coordinates. Input: a finished layout (gen/generate.lua) and
-- p = { seed (run seed), tier, theme, affixes = { id = true }, force = { role = archetype } (debug) }.
local Rng = require("scripts.core.rng")
local hash = require("scripts.core.hash")
local Population = require("scripts.dungeon.gen.population")

local A = {}

local K = 4096 -- packed tile key: y * K + x (same as gen/population.lua)
local function key(x, y) return y * K + x end

local function sorted_keys(t)
  local out = {}
  for k in pairs(t) do out[#out + 1] = k end
  table.sort(out)
  return out
end

--- Number of neighbours (corridors) of each room.
function A.degrees(layout)
  local d = {}
  for _, r in ipairs(layout.rooms) do d[r.id] = 0 end
  for _, e in ipairs(layout.edges) do d[e.a] = d[e.a] + 1; d[e.b] = d[e.b] + 1 end
  return d
end

--- Floor tiles of a room (sum of the row runs, cached on the layout table for this call chain).
function A.floor_area(layout, room)
  local C, n = layout.cell, 0
  for _, c in ipairs(room.cells) do
    local cell = layout.cells[c[1] .. ":" .. c[2]]
    if cell then
      for ly = 1, C do
        local runs = cell.rows[ly]
        for i = 1, #runs, 2 do n = n + runs[i + 1] - runs[i] + 1 end
      end
    end
  end
  return n
end

local function allowed(def, room, p, deg, cfg, area, layout)
  if def.min_area and area and area(room) < def.min_area then return false end
  -- the key room of a locked layout holds a puzzle; key-only archetypes go nowhere else
  if layout and room.role == "key" and layout.lock and not def.key_only then return false end
  if def.key_only and not (layout and layout.lock) then return false end
  if not def.roles[room.role] then return false end
  if p.tier < (def.min_tier or 1) then return false end
  if def.crossing and deg[room.id] < 2 then return false end
  if def.convex and room.shape == "cave" then return false end
  return true
end

local function weight(id, def, p, cfg, lcfg_affixes)
  local w = def.weight * ((cfg.themes[p.theme] or {})[id] or 1)
  if id == "ore_vein" and p.affixes and p.affixes.rich_veins then w = w * (p.rich_weight or 3) end
  return w
end

--- archetype id per room id. Deterministic for (layout, p).
function A.assign(layout, p, cfg)
  local deg = A.degrees(layout)
  local areas = {}
  local function area(room)
    if not areas[room.id] then areas[room.id] = A.floor_area(layout, room) end
    return areas[room.id]
  end
  local ids = sorted_keys(cfg.archetypes)
  for attempt = 0, cfg.attempts do
    local rng = Rng.new(hash.combine(p.seed, "archetypes", attempt))
    local map, count, ok = {}, {}, true
    for _, room in ipairs(layout.rooms) do
      local forced = p.force and p.force[room.role]
      if forced and p.exclude and p.exclude[forced] then forced = nil end
      local pick
      if forced and cfg.archetypes[forced] and allowed(cfg.archetypes[forced], room, p, deg, cfg, area, layout)
        and not (cfg.archetypes[forced].max and (count[forced] or 0) >= cfg.archetypes[forced].max) then
        pick = forced
      else
        local list = {}
        for _, id in ipairs(ids) do
          local def = cfg.archetypes[id]
          if allowed(def, room, p, deg, cfg, area, layout) and not (def.max and (count[id] or 0) >= def.max)
            and not (p.exclude and p.exclude[id]) then
            local w = weight(id, def, p, cfg)
            if w > 0 then list[#list + 1] = { id = id, w = w } end
          end
        end
        if attempt == cfg.attempts then
          pick = (list[1] and rng:weighted(list, "w").id) or cfg.fallback[room.role] or room.role
          if room.role == "antechamber" then pick = "antechamber" elseif room.role == "boss" then pick = "boss_chamber" end
        elseif #list == 0 then ok = false; break
        else pick = rng:weighted(list, "w").id end
      end
      map[room.id] = pick
      count[pick] = (count[pick] or 0) + 1
    end
    if ok and A.validate(layout, map, p, cfg) then return map end
  end
  -- unreachable in practice (the last attempt always fills every room)
  local map = {}
  for _, room in ipairs(layout.rooms) do map[room.id] = cfg.fallback[room.role] or room.role end
  return map
end

--- Checks an assignment: one antechamber, one boss chamber, roles, tiers, crossings, shapes, caps.
function A.validate(layout, map, p, cfg)
  local deg, count = A.degrees(layout), {}
  for _, room in ipairs(layout.rooms) do
    local id = map[room.id]
    local def = cfg.archetypes[id]
    if not def then return false, "room " .. room.id .. ": unknown archetype " .. tostring(id) end
    if not def.roles[room.role] then return false, id .. " on a " .. room.role .. " room" end
    if def.crossing and deg[room.id] < 2 then return false, id .. " on a dead end" end
    if def.convex and room.shape == "cave" then return false, id .. " in a cave" end
    if room.role == "key" and layout.lock and not def.key_only then return false, id .. " in the key room" end
    if def.min_area and A.floor_area(layout, room) < def.min_area then return false, id .. " in a small room" end
    if (p.tier or 99) < (def.min_tier or 1) then return false, id .. " below its tier" end
    count[id] = (count[id] or 0) + 1
    if def.max and count[id] > def.max then return false, id .. " over its cap" end
  end
  if count.antechamber ~= 1 or count.boss_chamber ~= 1 then return false, "antechamber/boss" end
  return true
end

-- Doors ---------------------------------------------------------------------------------------

--- The corridors of a room: { edge, point = {x, y} (2 tiles inside, on the corridor axis),
--- tiles = { {x, y} } (row across the corridor, `inset` tiles inside the room) }.
function A.door_rows(layout, room_id, inset)
  inset = inset or 1
  local C = layout.cell
  local room = layout.rooms[room_id]
  local out = {}
  for i, e in ipairs(layout.edges) do
    if e.a == room_id or e.b == room_id then
      local d = layout.doors[i]
      local lo = -math.floor(d.w / 2)
      -- which of the edge's two cells belongs to this room
      local mine
      for _, c in ipairs(room.cells) do
        if (c[1] == e.ax and c[2] == e.ay) or (c[1] == e.bx and c[2] == e.by) then mine = c end
      end
      local row, point = {}, nil
      if d.axis == "v" then
        local inside_left = mine[1] * C < d.pos
        local dir = inside_left and -1 or 1
        local x0 = inside_left and d.pos - 1 or d.pos
        for k = 0, d.w - 1 do row[#row + 1] = { x0 + dir * inset, d.c + lo + k } end
        point = { x0 + dir * 2, d.c }
      else
        local inside_top = mine[2] * C < d.pos
        local dir = inside_top and -1 or 1
        local y0 = inside_top and d.pos - 1 or d.pos
        for k = 0, d.w - 1 do row[#row + 1] = { d.c + lo + k, y0 + dir * inset } end
        point = { d.c, y0 + dir * 2 }
      end
      out[#out + 1] = { edge = i, point = point, tiles = row, other = e.a == room_id and e.b or e.a, vertical = d.axis == "h" }
    end
  end
  return out
end

--- Kind of a grid tile in the layout: "floor", "band" (walkable cave edge) or "void" (out of map).
function A.tile_kind(layout, x, y)
  local C = layout.cell
  local cx, cy = math.floor(x / C), math.floor(y / C)
  local cell = layout.cells[cx .. ":" .. cy]
  if not cell then return "void" end
  local lx, ly = x - cx * C, y - cy * C
  local function inside(runs)
    for i = 1, #runs, 2 do if lx >= runs[i] and lx <= runs[i + 1] then return true end end
    return false
  end
  if inside(cell.rows[ly + 1]) then return "floor" end
  if inside(cell.band[ly + 1]) then return "band" end
  return "void"
end

--- Tiles that carry a straight row (door or secret wall) on both sides to the cave edge: from each end,
--- outward along the row, until a void tile or a tile where `blocked(x, y)` (a rock); a side that finds
--- no edge within `max` tiles (open floor) gets nothing. Returns { {x, y} }.
function A.row_extension(layout, tiles, max, blocked)
  if #tiles == 0 then return {} end
  local dx, dy = 1, 0
  if #tiles > 1 and tiles[1][1] == tiles[2][1] then dx, dy = 0, 1 end
  local lo, hi = tiles[1], tiles[1]
  for _, t in ipairs(tiles) do
    if t[1] * dx + t[2] * dy < lo[1] * dx + lo[2] * dy then lo = t end
    if t[1] * dx + t[2] * dy > hi[1] * dx + hi[2] * dy then hi = t end
  end
  local out, sides = {}, {}
  for i, side in ipairs({ { lo, -1 }, { hi, 1 } }) do
    local t, s = side[1], side[2]
    local pending, closed = {}, false
    for k = 1, max do
      local x, y = t[1] + s * k * dx, t[2] + s * k * dy
      if A.tile_kind(layout, x, y) == "void" or (blocked and blocked(x, y)) then closed = true; break end
      pending[#pending + 1] = { x, y }
    end
    sides[i] = closed and pending or {}
    for _, p in ipairs(sides[i]) do out[#out + 1] = p end
  end
  return out, sides[1], sides[2]
end

--- A door line, symmetric: the row plus its two extensions (ordered from the low end to the high end)
--- split into the same number of walls on each side (the shorter extension) and gates in between (the
--- row and the extra length of the longer side), so the gates always stand in front of the corridor.
--- Returns gates, walls ({ {x, y} }).
function A.door_line(row, ext_lo, ext_hi)
  local dx = (#row > 1 and row[1][1] == row[2][1]) and 0 or 1
  local sorted = {}
  for _, t in ipairs(row) do sorted[#sorted + 1] = t end
  table.sort(sorted, function(a, b) return a[1] * dx + a[2] * (1 - dx) < b[1] * dx + b[2] * (1 - dx) end)
  local line = {}
  for i = #ext_lo, 1, -1 do line[#line + 1] = ext_lo[i] end
  for _, t in ipairs(sorted) do line[#line + 1] = t end
  for _, t in ipairs(ext_hi) do line[#line + 1] = t end
  local n = #line
  local side = math.min(#ext_lo, #ext_hi)
  local g = n - 2 * side
  local gates, walls = {}, {}
  for i, t in ipairs(line) do
    if i > side and i <= side + g then gates[#gates + 1] = t else walls[#walls + 1] = t end
  end
  return gates, walls
end

-- Features --------------------------------------------------------------------------------------

local function near_any(points, x, y, d)
  for _, pt in ipairs(points) do
    if (pt[1] - x) ^ 2 + (pt[2] - y) ^ 2 < d * d then return true end
  end
  return false
end

--- Picks up to n floor tiles at least `clear` from the door points and `spacing` from each other.
local function scatter(rng, cand, set, points, n, clear, spacing, foot)
  local out = {}
  if #cand == 0 then return out end
  for _ = 1, n * 12 do
    if #out >= n then break end
    local k = cand[rng:int(1, #cand)]
    local y = math.floor(k / K)
    local x = k - y * K
    local ok = not near_any(points, x, y, clear)
    if ok and foot then
      for dy = -foot, foot do
        for dx = -foot, foot do if not set[key(x + dx, y + dy)] then ok = false end end
      end
    end
    if ok then
      for _, o in ipairs(out) do
        if (o.x - x) ^ 2 + (o.y - y) ^ 2 < spacing * spacing then ok = false; break end
      end
    end
    if ok then out[#out + 1] = { x = x, y = y } end
  end
  return out
end

local function sorted_floor(layout, room)
  local set = Population.floor(layout, room)
  local cand = sorted_keys(set)
  return set, cand
end

--- 3-wide Manhattan path between two points, inside `set`.
local function path_tiles(set, a, b, width, out, vertical_first)
  local h = math.floor(width / 2)
  local function mark(x, y)
    for dy = -h, h do
      for dx = -h, h do
        local k = key(x + dx, y + dy)
        if set[k] then out[k] = true end
      end
    end
  end
  local x, y = a[1], a[2]
  mark(x, y)
  if vertical_first then
    while y ~= b[2] do y = y + (b[2] > y and 1 or -1); mark(x, y) end
  end
  while x ~= b[1] do x = x + (b[1] > x and 1 or -1); mark(x, y) end
  while y ~= b[2] do y = y + (b[2] > y and 1 or -1); mark(x, y) end
end

local FEATURES = {}

function FEATURES.acid_lake(layout, room, def, rng, p, set, cand, pts)
  local C = layout.cell
  local cx = math.floor(room.x * C + room.size * C / 2)
  local cy = math.floor(room.y * C + room.size * C / 2)
  local ford = {}
  for _, d in ipairs(A.door_rows(layout, room.id)) do path_tiles(set, d.point, { cx, cy }, def.ford_width, ford, d.vertical) end
  -- dry landing around each door: def.shore tiles, less when two doors are close (the lake must still
  -- separate them)
  local radius = {}
  for i, a in ipairs(pts) do
    local r = def.shore
    for j, b in ipairs(pts) do
      if i ~= j then
        local d = math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2)
        r = math.min(r, math.floor(d / 2) - 1)
      end
    end
    radius[i] = math.max(2, r)
  end
  local function landing(x, y)
    for i, pt in ipairs(pts) do
      if (pt[1] - x) ^ 2 + (pt[2] - y) ^ 2 < radius[i] * radius[i] then return true end
    end
    return false
  end
  local deep_list, ford_list, blocked = {}, {}, {}
  for _, k in ipairs(cand) do
    local y = math.floor(k / K)
    local x = k - y * K
    if ford[k] then
      if not landing(x, y) then ford_list[#ford_list + 1] = k; blocked[k] = true end
    elseif not landing(x, y) then
      deep_list[#deep_list + 1] = k
      blocked[k] = true
    end
  end
  return { deep = deep_list, ford = ford_list, blocked = blocked }
end

function FEATURES.gauntlet(layout, room, def, rng, p, set, cand, pts)
  local m = def.mines
  local n = math.min(m.max, m.base + m.per_tier * p.tier)
  local mines = scatter(rng, cand, set, pts, n, def.clearance, 2)
  local vents = scatter(rng, cand, set, pts, rng:int(def.vents.count[1], def.vents.count[2]), def.clearance, 5)
  local slows = scatter(rng, cand, set, pts, rng:int(def.slow.count[1], def.slow.count[2]), def.clearance, 6)
  return { mines = mines, vents = vents, slows = slows }
end

function FEATURES.worm_pit(layout, room, def, rng, p, set, cand, pts)
  return { cover = scatter(rng, cand, set, pts, rng:int(def.cover.count[1], def.cover.count[2]), def.cover.clearance, 5, 1) }
end

function FEATURES.ore_vein(layout, room, def, rng, p, set, cand, pts)
  local center = scatter(rng, cand, set, pts, 1, 6, 0)[1]
  if not center then return { ores = {} } end
  local ore = def.ores[rng:int(1, #def.ores)]
  local r = rng:int(def.radius[1], def.radius[2])
  local amount = def.amount.base + def.amount.per_tier * p.tier
  if p.affixes and p.affixes.rich_veins then amount = amount * (p.rich_amount or 2) end
  local ores = {}
  for dy = -r, r do
    for dx = -r, r do
      local x, y = center.x + dx, center.y + dy
      if dx * dx + dy * dy <= r * r and set[key(x, y)] and not near_any(pts, x, y, 3) then
        ores[#ores + 1] = { x = x, y = y, name = ore, amount = math.floor(amount * (1 - 0.5 * (dx * dx + dy * dy) / (r * r))) }
      end
    end
  end
  return { ores = ores, ore = ore, center = center }
end

function FEATURES.ichor_well(layout, room, def, rng, p, set, cand, pts)
  local wells = scatter(rng, cand, set, pts, rng:int(def.wells[1], def.wells[2]), 4, def.well_spacing, 1)
  for _, w in ipairs(wells) do w.name, w.amount = def.fluid, def.amount.base + def.amount.per_tier * p.tier end
  return { wells = wells }
end

function FEATURES.wreck_vault(layout, room, def, rng, p, set, cand, pts)
  local w = def.wrecks
  local wrecks = scatter(rng, cand, set, pts, rng:int(w.count[1], w.count[2]), 4, w.spacing, 2)
  for i, e in ipairs(wrecks) do
    e.name = w.names[rng:int(1, #w.names)]
    e.loot = {}
    for _, l in ipairs(w.loot) do
      if p.tier >= (l.min_tier or 1) then
        e.loot[#e.loot + 1] = { name = l.item, count = rng:int(l.count[1], l.count[2]) * (1 + math.floor(p.tier / 4)) }
      end
    end
    e.id = "r" .. room.id .. "w" .. i
  end
  return { wrecks = wrecks }
end

function FEATURES.secret(layout, room, def, rng, p, set, cand, pts)
  local walls = {}
  for _, d in ipairs(A.door_rows(layout, room.id, 1)) do
    for _, t in ipairs(d.tiles) do walls[#walls + 1] = { x = t[1], y = t[2] } end
  end
  return { walls = walls }
end

function FEATURES.treasure_vault(layout, room, def, rng, p, set, cand, pts)
  local trapped = rng:chance(def.trapped_chance)
  local out = { trapped = trapped }
  if trapped then
    out.mines = scatter(rng, cand, set, pts, 4 + math.floor(p.tier / 2), 3, 2)
  end
  return out
end

function FEATURES.merchant(layout, room, def, rng, p, set, cand, pts)
  local C = layout.cell
  local c = { math.floor(room.x * C + room.size * C / 2), math.floor(room.y * C + room.size * C / 2) }
  local spot = set[key(c[1], c[2])] and { x = c[1], y = c[2] } or scatter(rng, cand, set, pts, 1, 4, 0, 2)[1]
  return { market = spot }
end

--- Lair-affix features of a room: flooded puddles, overgrown trees at its doors.
local function affix_features(layout, room, p, out, rng, set, cand, pts, lcfg)
  local af = p.affixes or {}
  if not lcfg then return end
  if af.flooded and room.role ~= "antechamber" then
    local f = lcfg.affixes.flooded
    local puddles = {}
    for _, c in ipairs(scatter(rng, cand, set, pts, rng:int(f.puddles[1], f.puddles[2]), 4, 8)) do
      local r = rng:int(f.radius[1], f.radius[2])
      for dy = -r, r do
        for dx = -r, r do
          local k = key(c.x + dx, c.y + dy)
          if dx * dx + dy * dy <= r * r and set[k] then puddles[#puddles + 1] = k end
        end
      end
    end
    out.puddles = puddles
  end
  if af.overgrown and room.role ~= "antechamber" then
    local f = lcfg.affixes.overgrown
    local trees = {}
    for _, d in ipairs(A.door_rows(layout, room.id, 3)) do
      if rng:chance(f.chance) then
        for _, t in ipairs(d.tiles) do trees[#trees + 1] = { x = t[1], y = t[2], name = f.trees[rng:int(1, #f.trees)] } end
      end
    end
    out.trees = trees
  end
end

--- Features of a room for its archetype (plus the lair affixes in p.affixes when lcfg is given).
--- Always returns a table; `blocked` = tiles the population must avoid.
function A.features(layout, room, arch, p, cfg, lcfg)
  local def = cfg.archetypes[arch]
  local rng = Rng.new(hash.combine(p.seed, "features", room.id))
  local fn = FEATURES[arch]
  local out
  local set, cand, pts
  if fn or (p.affixes and (p.affixes.flooded or p.affixes.overgrown)) then
    set, cand = sorted_floor(layout, room)
    pts = {}
    for _, d in ipairs(A.door_rows(layout, room.id)) do pts[#pts + 1] = d.point end
  end
  out = fn and fn(layout, room, def, rng, p, set, cand, pts) or {}
  out.blocked = out.blocked or {}
  if set then affix_features(layout, room, p, out, rng, set, cand, pts, lcfg) end
  return out
end

return A
