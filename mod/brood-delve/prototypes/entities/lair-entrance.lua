-- One entrance prototype per theme, built from the vanilla spawner graphics (mask layer retinted).
local cfg = require("prototypes.config.lairs")
local fx_cfg = require("prototypes.config.fx")
local Fx = require("prototypes.fx")

local scale = cfg.entrance.scale

local function scale_box(box)
  return { { box[1][1] * scale, box[1][2] * scale }, { box[2][1] * scale, box[2][2] * scale } }
end

local function has_flag(layer, flag)
  for _, f in pairs(layer.flags or {}) do if f == flag then return true end end
  return false
end

local function retint(animations, tint)
  for _, anim in pairs(animations) do
    for _, layer in pairs(anim.layers or { anim }) do
      if has_flag(layer, "mask") then layer.tint = tint end
      layer.scale = (layer.scale or 1) * scale
      if layer.shift then layer.shift = { layer.shift[1] * scale, layer.shift[2] * scale } end
    end
  end
  return animations
end

local function custom_animations(theme)
  local path = "__brood-delve__/graphics/entity/lair-entrance/" .. theme
  -- ambient pixelfx loop: the static layers repeat their single frame over the effect's cycle
  local fx_name = "entrance-" .. theme
  local fx = fx_cfg.entrance and Fx.index()[fx_name]
  local static = { frame_count = 1, scale = 0.5, repeat_count = fx and fx.frames or nil,
                   animation_speed = fx and fx.frames / fx.ticks or nil }
  local function with(extra)
    local t = table.deepcopy(static)
    for k, v in pairs(extra) do t[k] = v end
    return t
  end
  local layers = {
    util.sprite_load(path, with({})),
    util.sprite_load(path .. "-shadow", with({ draw_as_shadow = true })),
    util.sprite_load(path .. "-glow", with({ draw_as_glow = true, blend_mode = "additive" })),
  }
  if fx then
    for _, layer in ipairs(Fx.layers(fx_name)) do layers[#layers + 1] = layer end
  end
  return { { layers = layers } }
end

local prototypes = {}
for _, theme in ipairs(cfg.themes.order) do
  local def = cfg.themes.defs[theme]
  local src = data.raw["unit-spawner"][def.spawner]
  if not src then error("[brood-delve] lair-entrance: missing vanilla spawner '" .. def.spawner .. "'") end
  prototypes[#prototypes + 1] = {
    type = "simple-entity-with-force",
    name = "bd-lair-entrance-" .. theme,
    localised_name = { "entity-name.bd-lair-entrance", { "bd-theme." .. theme } },
    localised_description = { "entity-description.bd-lair-entrance" },
    icons = { { icon = src.icon, icon_size = src.icon_size or 64, tint = def.tint } },
    flags = { "placeable-enemy", "placeable-off-grid", "not-repairable", "not-blueprintable",
              "not-deconstructable", "not-flammable" },
    subgroup = "enemies",
    order = "z[brood-delve]-" .. theme,
    max_health = 1000,
    is_military_target = false,
    selectable_in_game = true,
    collision_box = scale_box(src.collision_box),
    selection_box = scale_box(src.selection_box),
    map_color = { def.light[1], def.light[2], def.light[3] },
    render_layer = "object",
    animations = cfg.entrance.custom_sprite and custom_animations(theme)
      or retint(table.deepcopy(src.graphics_set.animations), def.tint),
  }
  if cfg.entrance.theme_signals then
    prototypes[#prototypes + 1] = {
      type = "virtual-signal",
      name = "bd-theme-" .. theme,
      localised_name = { "bd-theme." .. theme },
      icon = "__brood-delve__/graphics/icons/signal/theme-" .. theme:gsub("_", "-") .. ".png",
      subgroup = "virtual-signal",
      order = "z[brood-delve]-" .. theme,
    }
  end
end

data:extend(prototypes)
