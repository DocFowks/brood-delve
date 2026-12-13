-- Cave rooms by cellular automaton (pure). Internal grid: 1 = wall, 0 = open. Output mask: 1 = floor.
local Shapes = require("scripts.dungeon.gen.shapes")

local Cave = {}

local function margin(S, cfg) return cfg.room.margin_min end

--- Random fill: one u32 draw gives 4 tiles (one byte each, wall when byte < fill * 256).
function Cave.init(S, rng, cfg)
  local m = margin(S, cfg)
  local limit = math.floor(cfg.cave.fill * 256 + 0.5)
  local g = {}
  local bits, left = 0, 0
  for y = 0, S - 1 do
    for x = 0, S - 1 do
      local wall
      if x < m or y < m or x >= S - m or y >= S - m then
        wall = true
      else
        if left == 0 then bits, left = rng:u32(), 4 end
        local byte = bits % 256
        bits, left = (bits - byte) / 256, left - 1
        wall = byte < limit
      end
      g[y * S + x + 1] = wall and 1 or 0
    end
  end
  return g
end

--- One automaton step: wall if wall neighbours >= birth, or if already wall and >= survive.
function Cave.iterate(g, S, cfg)
  local m = margin(S, cfg)
  local birth, survive = cfg.cave.wall_birth, cfg.cave.wall_survive
  local out = {}
  for y = 0, S - 1 do
    for x = 0, S - 1 do
      local i = y * S + x + 1
      if x < m or y < m or x >= S - m or y >= S - m then
        out[i] = 1
      else
        local u, d = i - S, i + S
        local n = g[u - 1] + g[u] + g[u + 1] + g[i - 1] + g[i + 1] + g[d - 1] + g[d] + g[d + 1]
        out[i] = (n >= birth or (g[i] == 1 and n >= survive)) and 1 or 0
      end
    end
  end
  return out
end

local function regions(g, S)
  local label, sizes, n = {}, {}, 0
  for start = 1, S * S do
    if g[start] == 0 and not label[start] then
      n = n + 1
      local q, i, size = { start }, 1, 0
      label[start] = n
      local qn = 1
      while q[i] do
        local j = q[i]
        size = size + 1
        local x = (j - 1) % S
        -- out-of-range indexes read nil (never 0), so only the row wrap needs a guard
        local a, b = j - S, j + S
        if g[a] == 0 and not label[a] then label[a] = n; qn = qn + 1; q[qn] = a end
        if g[b] == 0 and not label[b] then label[b] = n; qn = qn + 1; q[qn] = b end
        if x > 0 and g[j - 1] == 0 and not label[j - 1] then label[j - 1] = n; qn = qn + 1; q[qn] = j - 1 end
        if x < S - 1 and g[j + 1] == 0 and not label[j + 1] then label[j + 1] = n; qn = qn + 1; q[qn] = j + 1 end
        i = i + 1
      end
      sizes[n] = size
    end
  end
  return label, sizes
end

--- Keeps the largest open region, joined to the room center by a 3-wide tunnel. Returns a floor mask.
function Cave.keep_central(g, S, cfg)
  local label, sizes = regions(g, S)
  local best, best_size = nil, 0
  for id, size in ipairs(sizes) do
    if size > best_size then best, best_size = id, size end
  end
  local mask = Shapes.empty(S)
  local c = S / 2
  if best then
    for i = 1, S * S do if label[i] == best then mask[i] = 1 end end
    if mask[c * S + c + 1] ~= 1 then
      -- nearest tile of the kept region, then a tunnel to the center
      local bx, by, bd = c, c, math.huge
      for i = 1, S * S do
        if mask[i] == 1 then
          local p = i - 1
          local x, y = p % S, (p - p % S) / S
          local d = math.abs(x - c) + math.abs(y - c)
          if d < bd then bx, by, bd = x, y, d end
        end
      end
      Shapes.tunnel(mask, S, c, c, bx, by, 3, false)
    end
  end
  -- guarantee a minimal open core
  for y = c - 2, c + 2 do for x = c - 2, c + 2 do mask[y * S + x + 1] = 1 end end
  return mask
end

return Cave
