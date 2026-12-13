-- Exit portal in the antechamber: entity, light, and the vanilla fallback when the sprite is off.
local dcfg = require("prototypes.config.dungeon")
local Fx = require("scripts.fx.fx")

local Portal = {}

Portal.NAME = "bd-exit-portal"

function Portal.create(surface, position)
  if not dcfg.portal.custom_sprite then
    local tiles = {}
    for dy = -1, 1 do
      for dx = -1, 1 do
        tiles[#tiles + 1] = { name = "hazard-concrete-left", position = { position.x + dx, position.y + dy } }
      end
    end
    surface.set_tiles(tiles, false)
  end
  local entity = surface.create_entity({ name = Portal.NAME, position = position, force = "neutral" })
  if entity then
    entity.destructible = false
    rendering.draw_light({ sprite = "utility/light_medium", scale = 2, intensity = 0.8,
      color = { 0.4, 0.9, 1 }, target = entity, surface = surface })
    if dcfg.portal.custom_sprite then Fx.attach("exit-portal", entity, "portal") end
  end
  return entity
end

return Portal
