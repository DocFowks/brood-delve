-- Places lairs on the map: candidate chunk generation + backfill of already generated chunks.
local cfg = require("prototypes.config.lairs")
local hash = require("scripts.core.hash")
local Scheduler = require("scripts.core.scheduler")
local PM = require("scripts.lair.placement_math")
local P = require("scripts.lair.params")
local Registry = require("scripts.lair.registry")
local Lifecycle = require("scripts.lair.lifecycle")

local Placement = {}
local CHUNK = 32

local function is_player_force(force)
  return force.name ~= "enemy" and force.name ~= "neutral" and (#force.players > 0 or force.name == "player")
end

local function tile_counts(surface, cx, cy, x, y)
  local r = cfg.placement.theme_sample_radius
  local x0, y0 = cx * CHUNK, cy * CHUNK -- clamp to the chunk: neighbours may not be generated yet
  local area = {
    { math.max(x0, x - r), math.max(y0, y - r) },
    { math.min(x0 + CHUNK, x + r), math.min(y0 + CHUNK, y + r) },
  }
  local counts = {}
  for _, tile in ipairs(surface.find_tiles_filtered({ area = area })) do
    counts[tile.name] = (counts[tile.name] or 0) + 1
  end
  return counts
end

--- Tries the desired spot, then alternative spots inside the same jitter window (spacing guarantee
--- preserved), then clears trees/rocks under the desired spot. Water and buildings still refuse.
local function find_position(surface, name, want, seed, rx, ry)
  local pl = cfg.placement
  local x0, y0 = want.cx * CHUNK + pl.jitter_min, want.cy * CHUNK + pl.jitter_min
  local span = pl.jitter_max - pl.jitter_min + 1
  local spots = { { want.x, want.y } }
  for k = 1, pl.alternative_spots do
    spots[#spots + 1] = { x0 + hash.combine(seed, surface.name, rx, ry, "alt-x", k) % span + 0.5,
                          y0 + hash.combine(seed, surface.name, rx, ry, "alt-y", k) % span + 0.5 }
  end
  for _, spot in ipairs(spots) do
    local pos = surface.find_non_colliding_position(name, spot, pl.place_search_radius, pl.place_search_precision)
    if pos then return pos end
  end
  local r = pl.clear_radius
  local area = { { want.x - r, want.y - r }, { want.x + r, want.y + r } }
  for _, e in ipairs(surface.find_entities_filtered({ area = area, type = { "tree", "simple-entity" }, force = "neutral" })) do
    e.destroy()
  end
  return surface.find_non_colliding_position(name, spots[1], pl.place_search_radius, pl.place_search_precision)
end

local function blocked_by_structures(surface, pos)
  local radius = cfg.placement.player_structure_clearance
  local foreign = surface.count_entities_filtered({ position = pos, radius = radius,
    force = { "enemy", "neutral" }, invert = true, limit = 64 })
  if foreign == 0 then return false end
  local characters = surface.count_entities_filtered({ position = pos, radius = radius, type = "character" })
  return foreign > characters
end

--- Evaluates one region once. Returns the new lair or nil.
function Placement.try_region(surface, rx, ry, p, overrides)
  local si = surface.index
  if not overrides and Registry.region_done(si, rx, ry) then return nil end
  local seed = surface.map_gen_settings.seed
  local want = overrides and overrides.want or PM.region_lair(seed, surface.name, rx, ry, p)
  if not want then
    Registry.mark_region(si, rx, ry, false)
    return nil
  end
  local tier = (overrides and overrides.tier)
    or PM.tier(want.dist, game.forces.enemy.get_evolution_factor(surface), P.tier())
  local theme = (overrides and overrides.theme)
    or PM.pick_theme(tile_counts(surface, want.cx, want.cy, want.x, want.y), tier,
                     hash.combine(seed, surface.name, rx, ry, "theme"), cfg.themes)
  local name = "bd-lair-entrance-" .. theme
  local pos = find_position(surface, name, want, seed, rx, ry)
  local reason
  if not pos then
    reason = "no_position"
  elseif not overrides and blocked_by_structures(surface, pos) then
    reason = "structure"
  end
  local entity
  if not reason then
    entity = surface.create_entity({ name = name, position = pos, force = "enemy" })
    if not entity then reason = "create_failed" end
  end
  if reason then
    Registry.reject(reason)
    if not overrides then Registry.mark_region(si, rx, ry, "rejected:" .. reason) end
    return nil
  end
  entity.destructible = false
  local lair = Registry.add({
    surface_index = si, position = { x = entity.position.x, y = entity.position.y },
    region = { rx, ry }, tier = tier, initial_tier = tier, theme = theme, state = "dormant",
    seed = hash.combine(seed, surface.name, rx, ry, "lair"),
    absorbed = 0, absorbed_total = 0, entity = entity, guards = {}, tags = {},
    created_tick = game.tick,
  })
  storage.lair_by_registration[script.register_on_object_destroyed(entity)] = lair.id
  if not overrides then Registry.mark_region(si, rx, ry, lair.id) end
  local chunk = { math.floor(lair.position.x / CHUNK), math.floor(lair.position.y / CHUNK) }
  for _, force in pairs(game.forces) do
    if is_player_force(force) and force.is_chunk_charted(surface, chunk) then
      Lifecycle.on_charted(lair, force)
    end
  end
  return lair
end

local function is_candidate(surface, cx, cy, R)
  local rx, ry = PM.region_of(cx, cy, R)
  local ccx, ccy = PM.candidate_chunk(surface.map_gen_settings.seed, surface.name, rx, ry, R,
    cfg.placement.region_margin_chunks)
  return ccx == cx and ccy == cy, rx, ry
end

function Placement.on_chunk_generated(e)
  if not P.is_lair_surface(e.surface) then return end
  local ok, rx, ry = is_candidate(e.surface, e.position.x, e.position.y, P.region_size())
  if ok then Placement.try_region(e.surface, rx, ry, P.placement(e.surface)) end
end

--- Queues every already generated candidate chunk (mod added to an existing save, or updated).
function Placement.enqueue_backfill()
  local R = P.region_size()
  for _, surface in pairs(game.surfaces) do
    if P.is_lair_surface(surface) then
      local regions = {}
      for chunk in surface.get_chunks() do
        if surface.is_chunk_generated(chunk) then
          local ok, rx, ry = is_candidate(surface, chunk.x, chunk.y, R)
          if ok and not Registry.region_done(surface.index, rx, ry) then regions[#regions + 1] = { rx, ry } end
        end
      end
      if #regions > 0 then
        Scheduler.push(storage.jobs, { kind = "lair_backfill", surface_index = surface.index, regions = regions, i = 1 })
      end
    end
  end
end

--- Scheduler handler: evaluates `budget` regions per call.
function Placement.backfill_job(job, budget)
  local surface = game.surfaces[job.surface_index]
  if not (surface and surface.valid) then return true, 1 end
  local p = P.placement(surface)
  local last = math.min(#job.regions, job.i + budget - 1)
  for k = job.i, last do
    Placement.try_region(surface, job.regions[k][1], job.regions[k][2], p)
  end
  local used = last - job.i + 1
  job.i = last + 1
  return job.i > #job.regions, used
end

return Placement
