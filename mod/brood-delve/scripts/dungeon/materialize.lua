-- Turns a generated layout into a Factorio surface: bounded lab-tile surface, theme tiles chunk by
-- chunk, then rocks and the exit portal. Every step is budgeted per tick (settings bd-gen-*).
local hash = require("scripts.core.hash")
local Rng = require("scripts.core.rng")
local dcfg = require("prototypes.config.dungeon")

local Materialize = {}

local CHUNK = 32
local OUT = "out-of-map"

--- Surface footprint in chunks (even, so the map bounds fall on chunk borders) and grid origin chunk.
function Materialize.footprint(layout)
  local m = dcfg.surface.margin_chunks
  local w = layout.grid_w + 2 * m
  local h = layout.grid_h + 2 * m
  w, h = w + w % 2, h + h % 2
  return w, h, -w / 2 + m, -h / 2 + m
end

function Materialize.surface_name(inst)
  return "bd-lair-" .. inst.lair_id .. "-" .. inst.run_n
end

function Materialize.create_surface(inst, lair_id)
  local w, h, ox, oy = Materialize.footprint(inst.layout)
  inst.wc, inst.hc, inst.ox, inst.oy = w, h, ox, oy
  local name = Materialize.surface_name(inst)
  if game.get_surface(name) then name = name .. "-" .. inst.id end
  local surface = game.create_surface(name, {
    seed = inst.layout_seed,
    width = w * CHUNK, height = h * CHUNK,
    default_enable_all_autoplace_controls = false,
    autoplace_settings = {
      entity = { treat_missing_as_default = false, settings = {} },
      tile = { treat_missing_as_default = false, settings = {} },
      decorative = { treat_missing_as_default = false, settings = {} },
    },
    no_enemies_mode = true,
    peaceful_mode = true,
  })
  surface.generate_with_lab_tiles = true
  local theme = dcfg.themes[inst.theme]
  surface.freeze_daytime = true
  surface.daytime = theme.daytime
  surface.min_brightness = theme.min_brightness
  surface.solar_power_multiplier = theme.solar
  surface.show_clouds = false
  surface.localised_name = { "bd.dungeon-surface-name", tostring(lair_id), { "bd-theme." .. inst.theme } }
  inst.surface_index = surface.index
  inst.surface_name = name
  inst.chunk_i = 1
  return surface
end

--- Floor tile picker: two octaves of smoothed value noise on a lattice of dcfg.floor_noise tiles, so the
--- theme's floor tiles form organic blobs (vanilla transitions blend them) instead of squares.
local function floor_picker(inst)
  local floors = dcfg.themes[inst.theme].floor
  local n = #floors
  local L, seed, cache = dcfg.floor_noise, inst.layout_seed, {}
  local function corner(octave, px, py)
    local k = (octave * 8192 + px) * 8192 + py
    local v = cache[k]
    if not v then
      v = hash.combine(seed, "floor", octave, px, py) % 1024 / 1024
      cache[k] = v
    end
    return v
  end
  local function noise(octave, x, y)
    local px, py = math.floor(x), math.floor(y)
    local tx, ty = x - px, y - py
    tx, ty = tx * tx * (3 - 2 * tx), ty * ty * (3 - 2 * ty)
    local a, b = corner(octave, px, py), corner(octave, px + 1, py)
    local c, d = corner(octave, px, py + 1), corner(octave, px + 1, py + 1)
    local top = a + (b - a) * tx
    return top + (c + (d - c) * tx - top) * ty
  end
  local blocks = {}
  -- around the portal and the spawn point the theme's last floor tile (water in flooded_burrows) gives
  -- way to the one before it: same blob shapes, no pool under the portal
  local clear, R2 = { inst.layout.portal, inst.layout.start_tile }, dcfg.floor_clear_radius ^ 2
  local function near_clear(x, y)
    for i = 1, 2 do
      local dx, dy = x - clear[i][1], y - clear[i][2]
      if dx * dx + dy * dy <= R2 then return true end
    end
    return false
  end
  return function(gx, gy)
    -- evaluated per 2x2 tile block (4x cheaper); vanilla tile transitions round the blocks off
    local bx, by = gx - gx % 2, gy - gy % 2
    local k = bx * 8192 + by
    local name = blocks[k]
    if name then return name end
    local v = (noise(0, bx / L, by / L) * 2 + noise(1, bx * 2.5 / L, by * 2.5 / L)) / 3
    -- stretch the mid-heavy distribution of averaged noise back over [0, 1]
    v = math.min(0.999, math.max(0, (v - 0.5) * 1.8 + 0.5))
    local idx = math.floor(v * n) + 1
    if idx == n and n > 1 and near_clear(bx, by) then idx = n - 1 end
    name = floors[idx]
    blocks[k] = name
    return name
  end
end

-- A chunk is laid out in two halves of 16 rows (set_tiles costs ~1 ms per 1024 tiles in game).
local HALF = CHUNK / 2

-- Scratch tile list reused by every half chunk (always fully rewritten before set_tiles, never
-- stored): avoids 1024 table allocations per half chunk.
local scratch = {}
for n = 1, CHUNK * HALF do scratch[n] = { name = OUT, position = { 0, 0 } } end

--- Tiles of one half chunk (absolute chunk coordinates, half 0 = rows 0-15, 1 = rows 16-31).
--- The returned list is a shared scratch buffer.
function Materialize.chunk_tiles(inst, ccx, ccy, pick, half)
  local x0, y0 = ccx * CHUNK, ccy * CHUNK
  local gcx, gcy = ccx - inst.ox, ccy - inst.oy
  local cell = inst.layout.cells[gcx .. ":" .. gcy]
  local edge = dcfg.themes[inst.theme].edge
  local n = 0
  local row = {}
  for ly = half * HALF, half * HALF + HALF - 1 do
    if cell then
      for x = 0, CHUNK - 1 do row[x] = OUT end
      local br, fr = cell.band[ly + 1], cell.rows[ly + 1]
      for i = 1, #br, 2 do for x = br[i], br[i + 1] do row[x] = edge end end
      for i = 1, #fr, 2 do
        for x = fr[i], fr[i + 1] do row[x] = pick(gcx * CHUNK + x, gcy * CHUNK + ly) end
      end
    end
    for lx = 0, CHUNK - 1 do
      n = n + 1
      local t = scratch[n]
      t.name = cell and row[lx] or OUT
      local p = t.position
      p[1], p[2] = x0 + lx, y0 + ly
    end
  end
  return scratch
end

local function chunk_at(inst, n)
  local i = n - 1
  return inst.ox - dcfg.surface.margin_chunks + i % inst.wc, inst.oy - dcfg.surface.margin_chunks + math.floor(i / inst.wc)
end

--- Chunk phase step. Chunks are requested a few ahead of the one being laid out (lab tiles: cheap).
--- Returns true when every chunk is done.
function Materialize.step_chunks(inst, surface, per_tick)
  local total = inst.wc * inst.hc
  local ahead = math.min(total, inst.chunk_i + per_tick * dcfg.surface.request_ahead)
  inst.requested = inst.requested or 0
  while inst.requested < ahead do
    inst.requested = inst.requested + 1
    local cx, cy = chunk_at(inst, inst.requested)
    surface.request_to_generate_chunks({ cx * CHUNK + 16, cy * CHUNK + 16 }, 0)
  end
  local pick = floor_picker(inst)
  for _ = 1, per_tick do
    -- decoratives of the last laid chunk take a slot of their own (they cost as much as the tiles)
    if inst.decor_pending then
      Materialize.decorate_chunk(inst, surface, inst.decor_pending[1], inst.decor_pending[2])
      inst.decor_pending = nil
      goto continue
    end
    if inst.chunk_i > total then return true end
    local ccx, ccy = chunk_at(inst, inst.chunk_i)
    if not surface.is_chunk_generated({ ccx, ccy }) then
      inst.chunk_wait = (inst.chunk_wait or 0) + 1
      if inst.chunk_wait == 120 then surface.force_generate_chunk_requests() end
      return false
    end
    local half = inst.chunk_half or 0
    -- correct_tiles = true: without it the engine does not update tile edges and every floor
    -- variation shows as hard squares
    surface.set_tiles(Materialize.chunk_tiles(inst, ccx, ccy, pick, half), true, true, true, false)
    if half == 0 then
      inst.chunk_half = 1
    else
      inst.chunk_half = 0
      if inst.layout.cells[(ccx - inst.ox) .. ":" .. (ccy - inst.oy)] then inst.decor_pending = { ccx, ccy } end
      inst.chunk_i = inst.chunk_i + 1
    end
    ::continue::
  end
  return inst.chunk_i > total and not inst.decor_pending
end

--- Decoratives of one chunk: dense on the band (cave edge), sparse on the floor. Positions follow a
--- geometric skip (one draw per decorative, not per tile), seeded per chunk: deterministic.
function Materialize.decorate_chunk(inst, surface, ccx, ccy)
  local cell = inst.layout.cells[(ccx - inst.ox) .. ":" .. (ccy - inst.oy)]
  if not cell then return end
  local theme, D = dcfg.themes[inst.theme], dcfg.decor
  local rng = Rng.new(hash.combine(inst.layout_seed, "decor", ccx, ccy))
  local list = {}
  local function scatter(runs_of, chance, names)
    local log_q = math.log(1 - chance)
    local skip = math.floor(math.log(1 - rng:float()) / log_q)
    for ly = 1, CHUNK do
      local runs = runs_of[ly]
      for i = 1, #runs, 2 do
        local len = runs[i + 1] - runs[i] + 1
        local at = 0
        while skip < len - at do
          local x = runs[i] + at + skip
          list[#list + 1] = { name = names[rng:int(1, #names)], amount = rng:int(1, D.amount_max),
                              position = { ccx * CHUNK + x, ccy * CHUNK + ly - 1 } }
          at = at + skip + 1
          skip = math.floor(math.log(1 - rng:float()) / log_q)
        end
        skip = skip - (len - at)
      end
    end
  end
  scatter(cell.band, D.band_chance, theme.decor)
  scatter(cell.rows, D.floor_chance, theme.floor_decor)
  -- collision checks (decoratives refused on water) only where the floor has water: they are costly
  if #list > 0 then surface.create_decoratives({ check_collision = theme.water or false, decoratives = list }) end
end

--- World position of a grid tile (tile center).
function Materialize.world(inst, gx, gy)
  return { x = inst.ox * CHUNK + gx + 0.5, y = inst.oy * CHUNK + gy + 0.5 }
end

--- Builds the entity list (rocks, sorted by cell key for determinism).
function Materialize.plan_entities(inst)
  local keys = {}
  for k in pairs(inst.layout.cells) do keys[#keys + 1] = k end
  table.sort(keys)
  local list = {}
  for _, k in ipairs(keys) do
    local cx, cy = k:match("^(%-?%d+):(%-?%d+)$")
    cx, cy = tonumber(cx), tonumber(cy)
    for _, r in ipairs(inst.layout.cells[k].rocks) do
      list[#list + 1] = { r[3], cx * CHUNK + r[1], cy * CHUNK + r[2] }
    end
  end
  inst.entities, inst.entity_i = list, 1
end

--- Entity phase step. Returns true when done.
function Materialize.step_entities(inst, surface, budget)
  local list = inst.entities
  for _ = 1, budget do
    local e = list[inst.entity_i]
    if not e then return true end
    local rock = surface.create_entity({ name = e[1], position = Materialize.world(inst, e[2], e[3]), force = "neutral" })
    if rock then rock.destructible, rock.minable_flag = false, false end -- cave walls
    inst.entity_i = inst.entity_i + 1
  end
  return list[inst.entity_i] == nil
end

--- Tile area of the whole surface footprint (for checks).
function Materialize.area(inst)
  local m = dcfg.surface.margin_chunks
  local x0, y0 = (inst.ox - m) * CHUNK, (inst.oy - m) * CHUNK
  return { { x0, y0 }, { x0 + inst.wc * CHUNK, y0 + inst.hc * CHUNK } }
end

return Materialize
