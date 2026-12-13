-- Validation of room masks and of a finished layout (pure).
local LockKey = require("scripts.dungeon.gen.lockkey")

local Validate = {}

--- A character fits at (x, y) when the 3x3 block around it is floor (value 1).
function Validate.passable(mask, S, x, y)
  if x < 1 or y < 1 or x > S - 2 or y > S - 2 then return false end
  for dy = -1, 1 do
    local row = (y + dy) * S
    for dx = -1, 1 do
      if mask[row + x + dx + 1] ~= 1 then return false end
    end
  end
  return true
end

--- Eroded mask: e[i] = true where a character fits (3x3 floor block). Separable, computed once.
function Validate.eroded(mask, S)
  local h, e = {}, {}
  for y = 0, S - 1 do
    local row = y * S
    for x = 1, S - 2 do
      local i = row + x + 1
      h[i] = mask[i - 1] == 1 and mask[i] == 1 and mask[i + 1] == 1
    end
  end
  for y = 1, S - 2 do
    local row = y * S
    for x = 1, S - 2 do
      local i = row + x + 1
      if h[i] and h[i - S] and h[i + S] then e[i] = true end
    end
  end
  return e
end

--- Tiles reachable through eroded tiles from (x0, y0); returns the seen set (index y*S+x+1) or nil.
function Validate.flood(e, S, x0, y0)
  local s = y0 * S + x0 + 1
  if not e[s] then return nil end
  local seen, q, i = { [s] = true }, { s }, 1
  while q[i] do
    local p = q[i]
    local x = (p - 1) % S
    local a, b, c, d = p - S, p + S, x > 0 and p - 1 or nil, x < S - 1 and p + 1 or nil
    if e[a] and not seen[a] then seen[a] = true; q[#q + 1] = a end
    if e[b] and not seen[b] then seen[b] = true; q[#q + 1] = b end
    if c and e[c] and not seen[c] then seen[c] = true; q[#q + 1] = c end
    if d and e[d] and not seen[d] then seen[d] = true; q[#q + 1] = d end
    i = i + 1
  end
  return seen
end

--- All points ({x, y} local) reachable from the first one through passable tiles.
function Validate.points_connected(mask, S, points, eroded)
  local e = eroded or Validate.eroded(mask, S)
  local seen = Validate.flood(e, S, points[1][1], points[1][2])
  if not seen then return false, 1 end
  for n = 2, #points do
    local p = points[n]
    if not seen[p[2] * S + p[1] + 1] then return false, n end
  end
  return true, seen
end

--- Full check of a generated result (used by tests and the offline simulation, not in game).
function Validate.result(r, cfg)
  local C = cfg.cell
  if r.floor_count < cfg.validate.min_tiles then return false, "too few tiles " .. r.floor_count end
  if r.floor_count > cfg.validate.max_tiles then return false, "too many tiles " .. r.floor_count end
  if not r.fallback then
    local ok, why = LockKey.check(r)
    if not ok then return false, why end
  end
  -- global flood over passable tiles (3x3 floor: a character fits) from the start tile; every room
  -- must hold at least one reached tile (corridors and doors are wide enough to walk through)
  local floor = {}
  local W = (r.grid_w + 1) * C
  for k, cell in pairs(r.cells) do
    local cx, cy = k:match("^(%-?%d+):(%-?%d+)$")
    local ox, oy = tonumber(cx) * C, tonumber(cy) * C
    for ly = 1, C do
      local runs = cell.rows[ly]
      for i = 1, #runs, 2 do
        for x = runs[i], runs[i + 1] do floor[(oy + ly - 1) * W + ox + x] = true end
      end
    end
  end
  local function passable(p)
    for dy = -W, W, W do
      if not (floor[p + dy - 1] and floor[p + dy] and floor[p + dy + 1]) then return false end
    end
    return true
  end
  local sx, sy = r.start_tile[1], r.start_tile[2]
  local s0 = sy * W + sx
  if not passable(s0) then return false, "start tile not passable" end
  if not floor[r.portal[2] * W + r.portal[1]] then return false, "portal not floor" end
  local seen, q, i = { [s0] = true }, { s0 }, 1
  while q[i] do
    local p = q[i]
    for _, d in ipairs({ 1, -1, W, -W }) do
      local n = p + d
      if not seen[n] and floor[n] and passable(n) then seen[n] = true; q[#q + 1] = n end
    end
    i = i + 1
  end
  for _, room in ipairs(r.rooms) do
    local reached = false
    for _, c in ipairs(room.cells) do
      for y = c[2] * C, c[2] * C + C - 1 do
        for x = c[1] * C, c[1] * C + C - 1 do
          if seen[y * W + x] then reached = true; break end
        end
        if reached then break end
      end
      if reached then break end
    end
    if not reached then return false, "room " .. room.id .. " (" .. room.role .. ") not walkable from start" end
  end
  return true
end

return Validate
