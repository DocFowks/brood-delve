-- Pure lair placement rules (no Factorio API). See docs/specs/2026-12-12-M1-overworld-lairs.md §3.
local hash = require("scripts.core.hash")
local Rng = require("scripts.core.rng")

local PM = {}
local CHUNK = 32
local TWO32 = 4294967296

function PM.region_of(cx, cy, R)
  return math.floor(cx / R), math.floor(cy / R)
end

--- The single candidate chunk of a region, kept `margin` chunks away from the region border.
function PM.candidate_chunk(seed, surface_name, rx, ry, R, margin)
  local inner = R - 2 * margin
  if inner < 1 then error("[brood-delve] placement: region too small for margin", 2) end
  local idx = hash.combine(seed, surface_name, rx, ry, "cand") % (inner * inner)
  return rx * R + margin + idx % inner, ry * R + margin + math.floor(idx / inner)
end

--- Probability of a lair at `dist` tiles from spawn.
function PM.density(dist, p)
  if dist <= p.min_distance then return 0 end
  if p.ramp_tiles <= 0 then return p.density end
  return p.density * math.min(1, (dist - p.min_distance) / p.ramp_tiles)
end

--- Desired lair of a region, or nil. Returns {cx, cy, x, y, rx, ry, dist}.
--- p = {region_size, margin, density, min_distance, ramp_tiles, jitter_min, jitter_max, spawn={x,y}}
function PM.region_lair(seed, surface_name, rx, ry, p)
  local cx, cy = PM.candidate_chunk(seed, surface_name, rx, ry, p.region_size, p.margin)
  local span = p.jitter_max - p.jitter_min + 1
  local x = cx * CHUNK + p.jitter_min + hash.combine(seed, surface_name, rx, ry, "x") % span + 0.5
  local y = cy * CHUNK + p.jitter_min + hash.combine(seed, surface_name, rx, ry, "y") % span + 0.5
  local dist = math.sqrt((x - p.spawn.x) ^ 2 + (y - p.spawn.y) ^ 2)
  local u = hash.combine(seed, surface_name, rx, ry, "spawn") / TWO32
  if u >= PM.density(dist, p) then return nil end
  return { cx = cx, cy = cy, x = x, y = y, rx = rx, ry = ry, dist = dist }
end

--- p = {tier_step, k_evo, max_tier}
function PM.tier(dist, evo, p)
  local t = 1 + math.floor(dist / p.tier_step) + math.floor(evo * p.k_evo)
  return math.max(1, math.min(p.max_tier, t))
end

--- Theme from tile counts {tile_name = n}. themes = config.themes. Deterministic for a given seed.
function PM.pick_theme(tile_counts, tier, seed, themes)
  local group_of = {}
  for group, tiles in pairs(themes.tile_groups) do
    for _, t in ipairs(tiles) do group_of[t] = group end
  end
  local total, frac = 0, {}
  for name, n in pairs(tile_counts) do
    total = total + n
    local g = group_of[name]
    if g then frac[g] = (frac[g] or 0) + n end
  end
  if total > 0 then
    for g, n in pairs(frac) do frac[g] = n / total end
  end
  if (frac.water or 0) >= themes.flood_threshold then return themes.flood_theme end

  local entries = {}
  for _, id in ipairs(themes.order) do
    local def = themes.defs[id]
    local w = 0
    if tier >= def.min_tier then
      w = def.base_weight
      for g, a in pairs(def.affinity) do w = w + a * (frac[g] or 0) end
    end
    entries[#entries + 1] = { id = id, w = w }
  end
  return Rng.new(seed):weighted(entries, "w").id
end

return PM
