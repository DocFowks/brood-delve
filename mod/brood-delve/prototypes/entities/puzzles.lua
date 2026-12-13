-- M6b entities: hive lock (reads circuit signals), power socket (stores energy), glyph signals, bosses
-- (scaled vanilla prototypes), egg sacs, shield pylons and the boss stickers. No graphics of our own
-- except the hive lock and glyph icons (generated assets).
local pcfg = require("prototypes.config.puzzles")
local bcfg = require("prototypes.config.bosses")
local boons_cfg = require("prototypes.config.boons")

local LOCK = "__brood-delve__/graphics/entity/hive-lock/hive-lock"
local function lock_layers(glow, tint)
  local t = { layers = {
    { filename = LOCK .. ".png", width = 160, height = 192, shift = util.by_pixel(0, -9.6), scale = 0.4, priority = "high", tint = tint },
    { filename = LOCK .. "-shadow.png", width = 160, height = 192, shift = util.by_pixel(8, -9.6), scale = 0.4,
      draw_as_shadow = true, priority = "high" },
  } }
  if glow then
    t.layers[#t.layers + 1] = { filename = LOCK .. "-glow.png", width = 160, height = 192, shift = util.by_pixel(0, -9.6),
      scale = 0.4, draw_as_glow = true, blend_mode = "additive", priority = "high" }
  end
  return t
end

local lamp = table.deepcopy(data.raw.lamp["small-lamp"])
lamp.name = pcfg.lock.entity
lamp.icon = "__brood-delve__/graphics/icons/signal/glyph-01.png"
lamp.icon_size = 64
lamp.flags = { "placeable-neutral", "not-blueprintable", "not-deconstructable" }
lamp.minable = nil
lamp.hidden = true
lamp.max_health = 2000
lamp.collision_box = { { -0.9, -0.9 }, { 0.9, 0.9 } }
lamp.selection_box = { { -1, -1.4 }, { 1, 1 } }
lamp.energy_source = { type = "void" }
lamp.picture_off = lock_layers(false)
lamp.picture_on = lock_layers(true)
lamp.circuit_wire_max_distance = 12
lamp.fast_replaceable_group = nil
lamp.next_upgrade = nil

local socket = table.deepcopy(data.raw["electric-energy-interface"]["electric-energy-interface"])
socket.name = pcfg.socket.entity
socket.flags = { "placeable-neutral", "not-blueprintable", "not-deconstructable" }
socket.minable = nil
socket.hidden = true
socket.max_health = 2000
socket.energy_source = { type = "electric", buffer_capacity = "1GJ", usage_priority = "secondary-input",
  input_flow_limit = "50MW", output_flow_limit = "0W" }
socket.energy_production = "0W"
socket.energy_usage = "0W"
socket.gui_mode = "none"
socket.continuous_animation = true

-- Shrine (M6c): the hive lock's carving, golden; opening it shows the boons on offer.
local shrine = table.deepcopy(lamp)
shrine.name = boons_cfg.shrine.entity
shrine.icon = "__brood-delve__/graphics/gui/rooms/shrine.png"
shrine.icon_size = 64
shrine.picture_off = lock_layers(false, { 1, 0.85, 0.4, 1 })
shrine.picture_on = lock_layers(true, { 1, 0.85, 0.4, 1 })
shrine.circuit_wire_max_distance = 0

local protos = { lamp, socket, shrine }

for i = 1, pcfg.lock.glyphs do
  protos[#protos + 1] = { type = "virtual-signal", name = ("%s%02d"):format(pcfg.lock.signal_prefix, i),
    icon = ("__brood-delve__/graphics/icons/signal/glyph-%02d.png"):format(i), icon_size = 64,
    subgroup = "virtual-signal", order = ("z[bd]-g[%02d]"):format(i) }
end

-- Bosses: deep copies, every sprite layer (shadows included) scaled, tinted mask layers.
local SKIP = { icon = true, icons = true }
local function rework(t, k, tint)
  if type(t) ~= "table" then return end
  if t.filename or t.filenames or t.stripes then
    t.scale = (t.scale or 1) * k
    if t.shift then t.shift = { (t.shift[1] or t.shift.x or 0) * k, (t.shift[2] or t.shift.y or 0) * k } end
    if t.tint and not t.draw_as_shadow then t.tint = tint end
  end
  for key, v in pairs(t) do
    if not SKIP[key] and key ~= "shift" and type(v) == "table" then rework(v, k, tint) end
  end
end
local function scale_box(b, k)
  if not b then return b end
  return { { b[1][1] * k, b[1][2] * k }, { b[2][1] * k, b[2][2] * k } }
end

-- 1.1.0 graphics: main + shadow + glow of graphics/entity/<name>/<name> (sidecars give size and shift).
local ART = "__brood-delve__/graphics/entity/"
local function art_layers(name)
  local p = ART .. name .. "/" .. name
  return {
    util.sprite_load(p, { priority = "high", scale = 0.5 }),
    util.sprite_load(p .. "-shadow", { priority = "high", scale = 0.5, draw_as_shadow = true }),
    util.sprite_load(p .. "-glow", { priority = "high", scale = 0.5, draw_as_glow = true, blend_mode = "additive" }),
  }
end

local Skins = require("prototypes.skins")

local KINDS = { "unit-spawner", "unit", "turret", "ammo-turret" }
for id, def in pairs(bcfg.bosses) do
  local base
  for _, kind in ipairs(KINDS) do base = base or (data.raw[kind] and data.raw[kind][def.base]) end
  local p = table.deepcopy(base)
  p.name = "bd-boss-" .. id
  p.localised_name = { "bd-boss." .. id }
  p.max_health = def.max_health
  p.autoplace = nil
  p.hidden = true
  p.minable = nil
  p.factoriopedia_simulation = nil
  p.collision_box = scale_box(p.collision_box, def.scale * 0.8)
  p.map_generator_bounding_box = scale_box(p.map_generator_bounding_box, def.scale)
  p.drawing_box_vertical_extension = p.drawing_box_vertical_extension and p.drawing_box_vertical_extension * def.scale
  p.selection_box = scale_box(p.selection_box, def.scale)
  p.map_color = { 1, 0.2, 0.2 }
  local corpse = def.skin and Skins.apply(p, def.skin)
  for key, v in pairs(p) do
    if not SKIP[key] and key ~= "collision_box" and key ~= "selection_box" and key ~= "map_generator_bounding_box" and type(v) == "table" then rework(v, def.scale, def.tint) end
  end
  if corpse then
    for key, v in pairs(corpse) do if not SKIP[key] and type(v) == "table" then rework(v, def.scale, def.tint) end end
    protos[#protos + 1] = corpse
  end
  if def.art then -- drawn at its own size: replaces the scaled vanilla body
    if p.type == "unit-spawner" then
      p.graphics_set.animations = { { layers = art_layers(def.art) } }
    elseif p.graphics_set and p.graphics_set.base_visualisation then
      p.graphics_set.base_visualisation = { animation = { layers = art_layers(def.art) } }
    else
      error("[brood-delve] bosses: no body to replace with art " .. def.art .. " on " .. p.name)
    end
  end
  protos[#protos + 1] = p
end

-- Broodlings (1.1.0): vanilla biters with the broodling skin, hatched from the egg sacs.
for _, unit in ipairs(bcfg.broodling.units) do
  local p = table.deepcopy(data.raw.unit[unit])
  if not p then error("[brood-delve] broodlings: no unit " .. unit) end
  p.name = "bd-" .. unit .. bcfg.broodling.suffix
  p.localised_name = { "bd-boss.broodling", { "entity-name." .. unit } }
  p.hidden, p.autoplace, p.factoriopedia_simulation = true, nil, nil
  protos[#protos + 1] = Skins.apply(p, bcfg.broodling.skin)
  protos[#protos + 1] = p
end

local function small(name, tint, health, map_color, art)
  return {
    type = "simple-entity-with-force", name = name, icon = "__brood-delve__/graphics/icons/signal/glyph-01.png", icon_size = 64,
    flags = { "placeable-neutral", "not-blueprintable", "not-deconstructable" }, hidden = true,
    max_health = health, collision_box = { { -0.7, -0.7 }, { 0.7, 0.7 } }, selection_box = { { -0.9, -1.2 }, { 0.9, 0.9 } },
    map_color = map_color, render_layer = "object", dying_explosion = "medium-explosion",
    picture = { layers = art and art_layers(art) or {
      { filename = LOCK .. ".png", width = 160, height = 192, shift = util.by_pixel(0, -6), scale = 0.25, tint = tint },
      { filename = LOCK .. "-shadow.png", width = 160, height = 192, shift = util.by_pixel(5, -6), scale = 0.25, draw_as_shadow = true },
    } },
  }
end
protos[#protos + 1] = small(bcfg.bosses.broodmother.signature.sac_entity, { 0.9, 0.6, 1, 1 }, 600, { 0.8, 0.4, 0.9 }, bcfg.art.sac)
protos[#protos + 1] = small(bcfg.pylon.entity, { 0.4, 0.9, 1, 1 }, 900, { 0.3, 0.8, 1 }, bcfg.art.pylon)

local function sticker(name, speed, tint)
  local s = table.deepcopy(data.raw.sticker["slowdown-sticker"])
  s.name = name
  s.target_movement_modifier = speed
  s.duration_in_ticks = 180
  if s.animation then s.animation.tint = tint end
  return s
end
protos[#protos + 1] = sticker(bcfg.bosses.behemoth_alpha.signature.charge_sticker, 2.5, { 1, 0.3, 0.2, 0.7 })
local enrage = sticker(bcfg.enrage.sticker, 1.4, { 1, 0.1, 0.1, 0.8 })
enrage.duration_in_ticks = 60 * 60 * 60
protos[#protos + 1] = enrage

-- boss icons for the boss bar
for id, def in pairs(bcfg.bosses) do
  protos[#protos + 1] = { type = "sprite", name = "bd-boss-icon-" .. id,
    filename = "__brood-delve__/graphics/gui/bosses/" .. def.icon .. ".png", size = 128, flags = { "gui-icon" } }
end

data:extend(protos)
