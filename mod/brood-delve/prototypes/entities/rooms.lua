-- Room entities (M6a, 1.0.1): the hive door (a vanilla gate, retinted, that never opens: it seals a swarm
-- hall, a key room or the boss chamber), the hive wall that carries a door row to the cave edge, and the
-- chitin wall (hides a secret room: only explosions hurt it). Real wall/gate prototypes, so the rows
-- connect like vanilla walls. No graphics of our own.
local R = require("prototypes.retint")
local rooms_cfg = require("prototypes.config.rooms")

local function hidden(e, name, tint, health, resistances, map_color)
  e.name = name
  R.retint(e, tint)
  e.icons, e.icon = R.icons_of(e, tint), nil
  e.flags = { "not-blueprintable", "not-deconstructable", "placeable-neutral", "not-upgradable" }
  e.hidden, e.minable, e.placeable_by = true, nil, nil
  e.next_upgrade, e.fast_replaceable_group = nil, nil
  e.max_health, e.resistances, e.map_color = health, resistances, map_color
  e.is_military_target = false
  return e
end

local function wall(name, tint, health, resistances, map_color)
  return hidden(table.deepcopy(data.raw.wall["stone-wall"]), name, tint, health, resistances, map_color)
end

local all_but_explosion = {}
for _, t in ipairs({ "physical", "impact", "fire", "acid", "poison", "laser", "electric" }) do
  all_but_explosion[#all_but_explosion + 1] = { type = t, percent = 100 }
end

local DOOR_TINT, DOOR_MAP = { 0.75, 0.35, 0.3, 1 }, { 0.6, 0.25, 0.2 }
data:extend({
  hidden(table.deepcopy(data.raw.gate.gate), rooms_cfg.door.entity, DOOR_TINT, 5000, nil, DOOR_MAP),
  wall(rooms_cfg.door.wall, DOOR_TINT, 5000, nil, DOOR_MAP),
  -- no map_color, like the cave rock walls: the secret room does not show on the map
  wall(rooms_cfg.archetypes.secret.wall, { 0.55, 0.45, 0.65, 1 }, 600, all_but_explosion, nil),
})

-- GUI icons of the room archetypes and lair affixes (generated assets, 64 px).
local lair_cfg = require("prototypes.config.lair_affixes")
local sprites = {}
for id in pairs(rooms_cfg.archetypes) do
  sprites[#sprites + 1] = { type = "sprite", name = "bd-room-" .. id, filename = "__brood-delve__/graphics/gui/rooms/"
    .. (id:gsub("_", "-")) .. ".png", size = 64, flags = { "gui-icon" } }
end
for id in pairs(lair_cfg.affixes) do
  sprites[#sprites + 1] = { type = "sprite", name = "bd-lair-affix-" .. id, filename = "__brood-delve__/graphics/gui/affixes/"
    .. (id:gsub("_", "-")) .. ".png", size = 64, flags = { "gui-icon" } }
end
data:extend(sprites)
