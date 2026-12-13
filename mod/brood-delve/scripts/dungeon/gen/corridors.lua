-- Doors between rooms and corridor carving inside each room mask (pure).
local Shapes = require("scripts.dungeon.gen.shapes")
local Validate = require("scripts.dungeon.gen.validate")

local Corridors = {}

--- One door per edge, on the border between the edge's two cells (global tile coordinates).
--- door = { edge, axis = "v" (vertical border at x = pos) | "h" (horizontal border at y = pos), pos, c, w }
function Corridors.doors(g, rng, cfg)
  local C, j = cfg.cell, cfg.corridor.door_jitter
  local out = {}
  for i, e in ipairs(g.edges) do
    local w = rng:int(cfg.corridor.width_min, cfg.corridor.width_max)
    local d
    if e.ay == e.by then
      d = { edge = i, axis = "v", pos = math.max(e.ax, e.bx) * C, c = e.ay * C + C / 2 + rng:int(-j, j), w = w }
    else
      d = { edge = i, axis = "h", pos = math.max(e.ay, e.by) * C, c = e.ax * C + C / 2 + rng:int(-j, j), w = w }
    end
    out[i] = d
  end
  return out
end

--- Carves the room side of `door` into `mask` (room at cell rx, ry, side S). Returns the local door point
--- (2 tiles inside the border, on the corridor axis) used by the connectivity check.
function Corridors.carve(mask, S, rx, ry, door, cfg)
  local C = cfg.cell
  local ox, oy = rx * C, ry * C
  local lo = -math.floor(door.w / 2)
  local function floor_at(x, y) return mask[y * S + x + 1] == 1 end
  local function set(x, y) if x >= 0 and y >= 0 and x < S and y < S then mask[y * S + x + 1] = 1 end end
  local start, dir, across0
  if door.axis == "v" then
    start = door.pos == ox and 0 or S - 1
    dir = start == 0 and 1 or -1
    across0 = door.c - oy + lo
    for step = 0, S / 2 do
      local x = start + dir * step
      local all = true
      for k = 0, door.w - 1 do if not floor_at(x, across0 + k) then all = false end end
      if all and step > 2 then break end
      for k = 0, door.w - 1 do set(x, across0 + k) end
    end
    return { start + dir * 2, door.c - oy }, false
  else
    start = door.pos == oy and 0 or S - 1
    dir = start == 0 and 1 or -1
    across0 = door.c - ox + lo
    for step = 0, S / 2 do
      local y = start + dir * step
      local all = true
      for k = 0, door.w - 1 do if not floor_at(across0 + k, y) then all = false end end
      if all and step > 2 then break end
      for k = 0, door.w - 1 do set(across0 + k, y) end
    end
    return { door.c - ox, start + dir * 2 }, true
  end
end

--- Makes every door point (and the room center) reachable; tunnels to the center when needed.
--- points[i] = { x, y, vertical_first }. Returns true when connected.
function Corridors.connect(mask, S, points)
  local c = S / 2
  local seen = Validate.flood(Validate.eroded(mask, S), S, c, c) or {}
  local tunneled = false
  for _, p in ipairs(points) do
    if not seen[p[2] * S + p[1] + 1] then
      Shapes.tunnel(mask, S, p[1], p[2], c, c, 3, p[3])
      tunneled = true
    end
  end
  if not tunneled then return true end
  local all = { { c, c } }
  for _, p in ipairs(points) do all[#all + 1] = { p[1], p[2] } end
  return (Validate.points_connected(mask, S, all))
end

return Corridors
