-- Brood Cache (loot) and Echo Cache (left on death). Opened with SHIFT + F; their glow loops are drawn
-- at runtime (scripts/fx/fx.lua) so a cache can go dark for the players who opened it.
local PATH = "__brood-delve__/graphics/entity/brood-cache/brood-cache"
local SCALE = 0.5

local function picture(tint)
  return {
    layers = {
      util.sprite_load(PATH, { scale = SCALE, tint = tint }),
      util.sprite_load(PATH .. "-shadow", { scale = SCALE, draw_as_shadow = true }),
    },
  }
end

local function cache(name, tint, map_color)
  return {
    type = "simple-entity-with-force",
    name = name,
    icon = "__base__/graphics/icons/wooden-chest.png",
    icon_size = 64,
    flags = { "not-blueprintable", "not-deconstructable", "not-rotatable", "placeable-off-grid", "not-flammable" },
    hidden = true,
    max_health = 1000,
    is_military_target = false,
    selectable_in_game = true,
    collision_box = { { -0.6, -0.4 }, { 0.6, 0.4 } },
    selection_box = { { -0.8, -0.8 }, { 0.8, 0.6 } },
    collision_mask = { layers = { object = true, player = true } },
    map_color = map_color,
    render_layer = "object",
    picture = picture(tint),
  }
end

data:extend({
  cache("bd-brood-cache", nil, { 1, 0.75, 0.2 }),
  cache("bd-echo-cache", { 0.65, 0.5, 1, 1 }, { 0.6, 0.45, 1 }),
})
