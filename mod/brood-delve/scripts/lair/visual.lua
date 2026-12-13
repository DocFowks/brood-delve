-- Light and map tags of a lair.
local cfg = require("prototypes.config.lairs")

local Visual = {}

local function intensity(state) return cfg.entrance.light_intensity[state] or 0 end

function Visual.update_light(lair)
  local entity = lair.entity
  if not (entity and entity.valid) then return end
  local level = intensity(lair.state)
  local light = lair.light
  if light and light.valid then
    if level <= 0 then light.destroy(); lair.light = nil else light.intensity = level end
    return
  end
  if level <= 0 then return end
  lair.light = rendering.draw_light({
    sprite = "utility/light_medium",
    scale = cfg.entrance.light_size / 8,
    intensity = level,
    color = cfg.themes.defs[lair.theme].light,
    target = entity,
    surface = entity.surface,
  })
end

local function tag_text(lair)
  return "T" .. lair.tier .. (lair.state == "raging" and " !" or "") .. (lair.state == "cleared" and " ✓" or "")
    .. (lair.state == "outpost" and " ⚑" or "")
end

--- Adds (or refreshes) the map tag of `lair` for `force`.
function Visual.tag_for(lair, force)
  local tag = lair.tags[force.index]
  if tag and tag.valid then
    tag.text = tag_text(lair)
    return
  end
  lair.tags[force.index] = force.add_chart_tag(game.surfaces[lair.surface_index], {
    position = lair.position,
    icon = cfg.entrance.theme_signals and { type = "virtual", name = "bd-theme-" .. lair.theme }
      or cfg.entrance.chart_tag_icon,
    text = tag_text(lair),
  })
end

function Visual.refresh_tags(lair)
  for force_index, tag in pairs(lair.tags) do
    if tag and tag.valid then tag.text = tag_text(lair) else lair.tags[force_index] = nil end
  end
end

function Visual.destroy(lair)
  if lair.light and lair.light.valid then lair.light.destroy() end
  lair.light = nil
  for i, tag in pairs(lair.tags) do
    if tag and tag.valid then tag.destroy() end
    lair.tags[i] = nil
  end
end

return Visual
