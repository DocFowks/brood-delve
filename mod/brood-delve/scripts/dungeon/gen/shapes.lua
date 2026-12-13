-- Room masks (pure). A mask is a flat array of S*S values, index y*S + x + 1:
-- 0 = nothing, 1 = floor, 2+ = edge band (ring 1, 2, ...), set by decor.
local Shapes = {}

function Shapes.empty(S)
  local m = {}
  for i = 1, S * S do m[i] = 0 end
  return m
end

local CORE = 2 -- rect rooms always contain the (2*CORE+1)^2 block around the center

local function range_containing(lo, hi, len, center, rng)
  -- start s with lo <= s, s + len - 1 <= hi, s <= center - CORE, center + CORE <= s + len - 1
  local a = math.max(lo, center + CORE - len + 1)
  local b = math.min(hi - len + 1, center - CORE)
  if b < a then return a end
  return rng:int(a, b)
end

--- shape: "rect" | "ellipse". antechamber: wide rect, exactly centered.
function Shapes.fill(shape, S, rng, cfg, antechamber)
  local R = cfg.room
  local m = antechamber and R.margin_min or rng:int(R.margin_min, R.margin_max)
  local avail = S - 2 * m
  local min_side = math.min(avail, antechamber and R.antechamber_min or R.min_size)
  local mask = Shapes.empty(S)
  local c = S / 2
  if shape == "rect" then
    local w, h = rng:int(min_side, avail), rng:int(min_side, avail)
    local x0, y0
    if antechamber then
      x0, y0 = c - math.floor(w / 2), c - math.floor(h / 2)
    else
      x0 = range_containing(m, S - 1 - m, w, c, rng)
      y0 = range_containing(m, S - 1 - m, h, c, rng)
    end
    for y = y0, y0 + h - 1 do
      for x = x0, x0 + w - 1 do mask[y * S + x + 1] = 1 end
    end
  elseif shape == "ellipse" then
    local rx = rng:int(math.ceil(min_side / 2), math.floor(avail / 2))
    local ry = rng:int(math.ceil(min_side / 2), math.floor(avail / 2))
    for y = 0, S - 1 do
      for x = 0, S - 1 do
        local dx, dy = (x + 0.5 - c) / rx, (y + 0.5 - c) / ry
        if dx * dx + dy * dy <= 1 then mask[y * S + x + 1] = 1 end
      end
    end
  else
    error("[brood-delve] shapes: unknown shape " .. tostring(shape))
  end
  return mask
end

--- Carves an L-shaped tunnel of width w from (x0,y0) to (x1,y1). vertical_first picks the bend.
function Shapes.tunnel(mask, S, x0, y0, x1, y1, w, vertical_first)
  local lo = -math.floor((w - 1) / 2)
  local hi = lo + w - 1
  local function set(x, y)
    if x >= 0 and y >= 0 and x < S and y < S then
      local i = y * S + x + 1
      if mask[i] ~= 1 then mask[i] = 1 end
    end
  end
  local function hline(y, xa, xb)
    local s = xa <= xb and 1 or -1
    for x = xa, xb, s do for o = lo, hi do set(x, y + o) end end
    for o = lo, hi do for k = lo, hi do set(xb + k, y + o) end end
  end
  local function vline(x, ya, yb)
    local s = ya <= yb and 1 or -1
    for y = ya, yb, s do for o = lo, hi do set(x + o, y) end end
    for o = lo, hi do for k = lo, hi do set(x + o, yb + k) end end
  end
  if vertical_first then
    vline(x0, y0, y1); hline(y1, x0, x1)
  else
    hline(y0, x0, x1); vline(x1, y0, y1)
  end
end

return Shapes
