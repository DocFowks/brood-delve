-- Edge band around the floor and rock placement in it (pure).
local Decor = {}

--- Adds rings 1..width around the floor (Chebyshev distance): ring k gets value k + 1. Floor stays 1.
--- Only tiles inside [rx0, rx1] x [ry0, ry1] are written (default: the whole mask); the distance
--- transform runs on that region grown by `width`, which is exact for the written tiles.
function Decor.band(mask, S, width, rx0, ry0, rx1, ry1)
  rx0, ry0, rx1, ry1 = rx0 or 0, ry0 or 0, rx1 or S - 1, ry1 or S - 1
  local x0, y0 = math.max(0, rx0 - width), math.max(0, ry0 - width)
  local x1, y1 = math.min(S - 1, rx1 + width), math.min(S - 1, ry1 + width)
  local INF = width + 1
  local d = {}
  for y = y0, y1 do
    for x = x0, x1 do
      local i = y * S + x + 1
      d[i] = mask[i] == 1 and 0 or INF
    end
  end
  for y = y0, y1 do
    for x = x0, x1 do
      local i = y * S + x + 1
      local v = d[i]
      if v > 0 then
        if x > x0 and d[i - 1] + 1 < v then v = d[i - 1] + 1 end
        if y > y0 then
          local u = i - S
          if d[u] + 1 < v then v = d[u] + 1 end
          if x > x0 and d[u - 1] + 1 < v then v = d[u - 1] + 1 end
          if x < x1 and d[u + 1] + 1 < v then v = d[u + 1] + 1 end
        end
        d[i] = v
      end
    end
  end
  for y = y1, y0, -1 do
    for x = x1, x0, -1 do
      local i = y * S + x + 1
      local v = d[i]
      if v > 0 then
        if x < x1 and d[i + 1] + 1 < v then v = d[i + 1] + 1 end
        if y < y1 then
          local w = i + S
          if d[w] + 1 < v then v = d[w] + 1 end
          if x > x0 and d[w - 1] + 1 < v then v = d[w - 1] + 1 end
          if x < x1 and d[w + 1] + 1 < v then v = d[w + 1] + 1 end
        end
        d[i] = v
        if v <= width and mask[i] == 0 and x >= rx0 and x <= rx1 and y >= ry0 and y <= ry1 then
          mask[i] = v + 1
        end
      end
    end
  end
end

--- Cave wall rocks, for each rule of cfg.rocks (wall, inner): tiles of the rule's ring (mask value
--- ring + 1) inside the region, at least border_keepout tiles from it, rocks at least `stride` apart.
--- names = weighted list { {name, weight}, ... }. Returns {{x, y, name}} in mask coordinates.
function Decor.rocks(mask, S, rng, cfg, names, rx0, ry0, rx1, ry1)
  rx0, ry0, rx1, ry1 = rx0 or 0, ry0 or 0, rx1 or S - 1, ry1 or S - 1
  local R = cfg.rocks
  local keep = R.border_keepout
  local out, blocked = {}, {}
  for _, rule in ipairs({ R.wall, R.inner }) do
    local value, st = rule.ring + 1, rule.stride
    for y = ry0 + keep, ry1 - keep do
      for x = rx0 + keep, rx1 - keep do
        local i = y * S + x + 1
        if mask[i] == value and not blocked[i] and rng:chance(rule.chance) then
          out[#out + 1] = { x, y, rng:weighted(names, "weight").name }
          for by = math.max(0, y - st + 1), math.min(S - 1, y + st - 1) do
            for bx = math.max(0, x - st + 1), math.min(S - 1, x + st - 1) do blocked[by * S + bx + 1] = true end
          end
        end
      end
    end
  end
  return out
end

return Decor
