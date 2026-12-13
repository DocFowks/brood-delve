-- Builds rule parameters from mod settings + design config (game API: settings, game, storage).
local cfg = require("prototypes.config.lairs")

local P = {}

local function g(name) return settings.global[name].value end

--- Region size is locked the first time lairs are placed: changing it later would break the
--- one-lair-per-region guarantee for already evaluated regions.
function P.region_size()
  if not storage.region_size then storage.region_size = g("bd-lair-region-size") end
  return storage.region_size
end

function P.is_lair_surface(surface)
  for _, name in ipairs(cfg.surfaces) do
    if surface.name == name then return true end
  end
  return false
end

function P.placement(surface)
  local spawn = game.forces.player.get_spawn_position(surface)
  return {
    region_size = P.region_size(),
    margin = cfg.placement.region_margin_chunks,
    density = g("bd-lair-density"),
    min_distance = g("bd-lair-min-spawn-distance"),
    ramp_tiles = cfg.placement.density_ramp_tiles,
    jitter_min = cfg.placement.jitter_min,
    jitter_max = cfg.placement.jitter_max,
    spawn = { x = spawn.x, y = spawn.y },
  }
end

function P.tier()
  return { tier_step = g("bd-tier-step-tiles"), k_evo = cfg.tier.k_evo, max_tier = settings.startup["bd-max-tier"].value }
end

function P.growth()
  local gr = cfg.growth
  return {
    growth_base = gr.growth_base, growth_exp = gr.growth_exp,
    raging_tier_gain = gr.raging_tier_gain, raging_total = gr.raging_total,
    max_tier = settings.startup["bd-max-tier"].value,
  }
end

return P
