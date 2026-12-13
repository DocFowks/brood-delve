-- Exit portal placed in each dungeon antechamber (SHIFT + F next to it to leave the dungeon).
local cfg = require("prototypes.config.dungeon")

local PATH = "__brood-delve__/graphics/entity/exit-portal/exit-portal"

local function animation()
  if not cfg.portal.custom_sprite then
    return { filename = "__core__/graphics/empty.png", size = 1, frame_count = 1 }
  end
  return {
    layers = {
      util.sprite_load(PATH, { frame_count = 16, scale = cfg.portal.scale, animation_speed = cfg.portal.animation_speed }),
      util.sprite_load(PATH .. "-glow", { frame_count = 16, scale = cfg.portal.scale,
        animation_speed = cfg.portal.animation_speed, draw_as_glow = true, blend_mode = "additive" }),
    },
  }
end

data:extend({
  {
    type = "simple-entity-with-force",
    name = "bd-exit-portal",
    icon = "__base__/graphics/icons/lab.png",
    icon_size = 64,
    flags = { "not-blueprintable", "not-deconstructable", "not-rotatable", "placeable-off-grid", "not-flammable" },
    hidden = true,
    max_health = 1000,
    is_military_target = false,
    selectable_in_game = true,
    collision_box = { { -1.2, -1.2 }, { 1.2, 1.2 } },
    selection_box = { { -1.5, -1.5 }, { 1.5, 1.5 } },
    collision_mask = { layers = {} },
    map_color = { 0.3, 0.9, 1 },
    render_layer = "lower-object",
    animations = { animation() },
  },
})
