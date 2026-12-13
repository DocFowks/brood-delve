local T = require("lib.t")
local PM = require("scripts.lair.placement_math")
local cfg = require("prototypes.config.lairs")

local function params(over)
  local p = {
    region_size = 8, margin = cfg.placement.region_margin_chunks,
    density = 0.55, min_distance = 300, ramp_tiles = cfg.placement.density_ramp_tiles,
    jitter_min = cfg.placement.jitter_min, jitter_max = cfg.placement.jitter_max,
    spawn = { x = 0, y = 0 },
  }
  for k, v in pairs(over or {}) do p[k] = v end
  return p
end

T.suite("placement_math")

T.it("region_of floors negative chunk coordinates", function()
  local rx, ry = PM.region_of(-1, 7, 8)
  T.eq(rx, -1); T.eq(ry, 0)
  rx, ry = PM.region_of(-8, -9, 8)
  T.eq(rx, -1); T.eq(ry, -2)
end)

T.it("candidate chunk is inside the region, away from its border", function()
  for rx = -20, 20, 3 do
    for ry = -20, 20, 7 do
      local cx, cy = PM.candidate_chunk(42, "nauvis", rx, ry, 8, 1)
      T.truthy(cx >= rx * 8 + 1 and cx <= rx * 8 + 6, "cx " .. cx)
      T.truthy(cy >= ry * 8 + 1 and cy <= ry * 8 + 6, "cy " .. cy)
    end
  end
end)

T.it("same seed gives the same lairs; another seed differs", function()
  local p = params()
  local same, diff = 0, 0
  for rx = -30, 30 do
    local a = PM.region_lair(1234, "nauvis", rx, 5, p)
    local b = PM.region_lair(1234, "nauvis", rx, 5, p)
    local c = PM.region_lair(9999, "nauvis", rx, 5, p)
    T.eq(a and a.x, b and b.x); T.eq(a and a.y, b and b.y)
    if a and c and (a.x ~= c.x or a.y ~= c.y) then diff = diff + 1 end
    if a then same = same + 1 end
  end
  T.truthy(same > 10, "too few lairs: " .. same)
  T.truthy(diff > 5, "seed has no effect")
end)

T.it("no lair closer to spawn than min_distance", function()
  local p = params()
  for rx = -6, 6 do
    for ry = -6, 6 do
      local l = PM.region_lair(7, "nauvis", rx, ry, p)
      if l then T.truthy(math.sqrt(l.x * l.x + l.y * l.y) >= p.min_distance, "too close") end
    end
  end
end)

T.it("lairs are at least 64 tiles apart (20 000 regions)", function()
  local p = params({ min_distance = 0, ramp_tiles = 0, density = 1 })
  local grid = {}
  for rx = -70, 70 do
    grid[rx] = {}
    for ry = -70, 70 do grid[rx][ry] = PM.region_lair(5, "nauvis", rx, ry, p) end
  end
  local min_d = math.huge
  for rx = -70, 69 do
    for ry = -70, 69 do
      local a = grid[rx][ry]
      for _, o in ipairs({ { 1, 0 }, { 0, 1 }, { 1, 1 }, { 1, -1 } }) do
        local row = grid[rx + o[1]]
        local b = row and row[ry + o[2]]
        if a and b then
          local d = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
          if d < min_d then min_d = d end
        end
      end
    end
  end
  T.truthy(min_d >= 64, "min distance " .. min_d)
end)

T.it("presence rate matches density far from spawn", function()
  local p = params({ density = 0.4 })
  local n, hit = 0, 0
  for rx = 50, 149 do
    for ry = 50, 149 do
      n = n + 1
      if PM.region_lair(77, "nauvis", rx, ry, p) then hit = hit + 1 end
    end
  end
  T.truthy(math.abs(hit / n - 0.4) < 0.03, "rate " .. hit / n)
end)

T.it("density ramps from min distance", function()
  local p = params({ min_distance = 300, ramp_tiles = 200, density = 0.5 })
  T.eq(PM.density(299, p), 0)
  T.eq(PM.density(300, p), 0)
  T.eq(PM.density(400, p), 0.25)
  T.eq(PM.density(10000, p), 0.5)
  T.eq(PM.density(1000, params({ ramp_tiles = 0, density = 0.5 })), 0.5)
end)

T.it("tier is monotonic in distance, adds evolution, and is clamped", function()
  local p = { tier_step = 400, k_evo = cfg.tier.k_evo, max_tier = 10 }
  T.eq(PM.tier(0, 0, p), 1)
  T.eq(PM.tier(399, 0, p), 1)
  T.eq(PM.tier(400, 0, p), 2)
  local prev = 0
  for d = 0, 6000, 100 do
    local t = PM.tier(d, 0, p)
    T.truthy(t >= prev, "not monotonic")
    prev = t
  end
  T.eq(PM.tier(100000, 0, p), 10)
  T.truthy(PM.tier(0, 1, p) > PM.tier(0, 0, p), "evolution ignored")
end)

T.it("theme follows the local tiles and is reproducible", function()
  local themes = cfg.themes
  local water = { water = 60, ["grass-1"] = 165 }
  T.eq(PM.pick_theme(water, 3, 1, themes), "flooded_burrows")
  local sand = { ["sand-1"] = 200, ["sand-2"] = 25 }
  local counts = {}
  for s = 1, 300 do
    local t = PM.pick_theme(sand, 3, s, themes)
    counts[t] = (counts[t] or 0) + 1
  end
  T.truthy((counts.acid_wastes or 0) > 150, "sand should favour acid_wastes")
  T.eq(counts.ember_rift, nil) -- min tier not reached
  T.eq(PM.pick_theme(sand, 3, 17, themes), PM.pick_theme(sand, 3, 17, themes))
  local red = { ["red-desert-1"] = 225 }
  local seen = false
  for s = 1, 300 do if PM.pick_theme(red, 6, s, themes) == "ember_rift" then seen = true end end
  T.truthy(seen, "ember_rift never picked at tier 6 on red desert")
end)

T.it("unknown tiles still give a valid theme", function()
  local t = PM.pick_theme({ ["modded-tile"] = 225 }, 1, 3, cfg.themes)
  T.truthy(cfg.themes.defs[t] ~= nil, "invalid theme " .. tostring(t))
end)
