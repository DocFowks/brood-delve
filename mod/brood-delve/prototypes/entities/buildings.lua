-- M7 unique buildings: vanilla entities deep-copied and retinted (no graphics of our own), their items and
-- recipes (one schematic each, hive core for the late ones), the outpost wellhead and the Extraction Link.
local mcfg = require("prototypes.config.materials")
local I = mcfg.items
local G = "__brood-delve__/graphics/"
local TINT = { 0.7, 1, 0.55, 1 }

local R = require("prototypes.retint")
local retint, icons_of = R.retint, R.icons_of

local protos = {}

--- Copies data.raw[type][base] as `name`, retinted, with its item and recipe.
local function building(type, base, name, ingredients, tint, extra)
  local e = table.deepcopy(data.raw[type][base])
  e.name = name
  retint(e, tint or TINT)
  e.icons, e.icon = icons_of(data.raw[type][base], tint or TINT), nil
  e.minable = { mining_time = 0.3, result = name }
  e.next_upgrade, e.fast_replaceable_group = nil, nil
  e.placeable_by = nil
  for k, v in pairs(extra or {}) do e[k] = v end
  protos[#protos + 1] = e
  protos[#protos + 1] = { type = "item", name = name, icons = e.icons, subgroup = "bd-materials",
                          order = "m[building]-" .. name, stack_size = 10, place_result = name }
  local ing = {}
  for _, it in ipairs(ingredients) do ing[#ing + 1] = { type = "item", name = it[1], amount = it[2] } end
  protos[#protos + 1] = { type = "recipe", name = name, enabled = false, energy_required = 10, ingredients = ing,
                          results = { { type = "item", name = name, amount = 1 } } }
  return e
end

-- Chitin wall (players): strong against physical / acid, weak to explosions. Bulk item: no schematic.
local wall = building("wall", "stone-wall", "bd-chitin-wall-player", { { I.chitin_plate, 2 } }, { 0.75, 0.6, 0.9, 1 },
  { max_health = 600 })
wall.resistances = {
  { type = "physical", decrease = 5, percent = 40 }, { type = "acid", percent = 70 }, { type = "impact", percent = 50 },
  { type = "fire", percent = 50 }, { type = "explosion", percent = -20 },
}
protos[#protos].stack_size = 100
protos[#protos].energy_required = 1

-- Acid sprayer: a flamethrower turret that sprays Ichor as an acid stream.
local stream = table.deepcopy(data.raw.stream["flamethrower-fire-stream"])
stream.name = "bd-acid-stream"
retint(stream, { 0.6, 1, 0.3, 1 })
-- Acid versions of the flamethrower's ground flame and burning sticker (green, acid damage).
local ACID = { 0.55, 1, 0.3, 1 }
local flame = table.deepcopy(data.raw.fire["fire-flame"])
flame.name = "bd-acid-flame"
retint(flame, ACID)
flame.damage_per_tick = { amount = flame.damage_per_tick.amount, type = "acid" }
flame.spawn_entity = nil
flame.burnt_patch_pictures = nil
protos[#protos + 1] = flame
local sticker = table.deepcopy(data.raw.sticker["fire-sticker"])
sticker.name = "bd-acid-sticker"
retint(sticker, ACID)
if sticker.damage_per_tick then sticker.damage_per_tick.type = "acid" end
sticker.spread_fire_entity = nil
protos[#protos + 1] = sticker
local function to_acid(t)
  if type(t) ~= "table" then return end
  if t.type == "damage" and t.damage and t.damage.type == "fire" then t.damage.type = "acid" end
  if t.type == "create-fire" and t.entity_name == "fire-flame" then t.entity_name = "bd-acid-flame" end
  if t.type == "create-sticker" and t.sticker == "fire-sticker" then t.sticker = "bd-acid-sticker" end
  for _, v in pairs(t) do to_acid(v) end
end
to_acid(stream)
protos[#protos + 1] = stream
local sprayer = building("fluid-turret", "flamethrower-turret", "bd-acid-sprayer",
  { { I.schematic, 1 }, { I.chitin_plate, 20 }, { "pipe", 10 }, { "engine-unit", 5 } })
sprayer.attack_parameters.fluids = { { type = I.ichor, damage_modifier = 1.3 } }
local function swap_stream(t)
  if type(t) ~= "table" then return end
  if t.stream == "flamethrower-fire-stream" then t.stream = "bd-acid-stream" end
  for _, v in pairs(t) do swap_stream(v) end
end
swap_stream(sprayer.attack_parameters)


-- Brood incubator: fish / wood / chitin into Ichor.
local inc = building("assembling-machine", "assembling-machine-2", "bd-brood-incubator",
  { { I.schematic, 1 }, { "assembling-machine-2", 1 }, { I.chitin_plate, 10 } })
inc.crafting_categories = { "bd-incubation" }
inc.crafting_speed = 1
inc.module_slots = 2

-- Ichor generator: a steam engine burning Ichor.
local gen = building("generator", "steam-engine", "bd-ichor-generator",
  { { I.schematic, 1 }, { "steam-engine", 1 }, { I.hive_core, 1 }, { I.chitin_plate, 10 } })
gen.burns_fluid = true
gen.scale_fluid_usage = true
gen.fluid_box.filter = I.ichor
gen.fluid_usage_per_tick = 0.06
gen.effectivity = 1
gen.max_power_output = "3.6MW"

-- Hive drill: a stronger electric mining drill that pollutes a lot (it attracts attacks).
local drill = building("mining-drill", "electric-mining-drill", "bd-hive-drill",
  { { I.schematic, 1 }, { "electric-mining-drill", 1 }, { I.hive_core, 1 }, { I.chitin_plate, 10 } })
drill.effect_receiver = { base_effect = { productivity = 0.3 } }
drill.mining_speed = 0.75
drill.energy_source.emissions_per_minute = { pollution = 40 }

-- Pheromone beacon: a powered radar whose script removes pollution around it (config beacon).
local beacon = building("radar", "radar", "bd-pheromone-beacon",
  { { I.schematic, 1 }, { "radar", 1 }, { I.hive_core, 1 }, { I.xeno_data, 10 } }, { 0.6, 1, 0.75, 1 })
beacon.energy_usage = "2MW"
beacon.max_distance_of_sector_revealed = 0
beacon.max_distance_of_nearby_sector_revealed = 1

-- Xeno analyzer: Insight (turns xeno data into research progress, capped per hour).
local an = building("assembling-machine", "assembling-machine-1", "bd-xeno-analyzer",
  { { I.schematic, 1 }, { "lab", 1 }, { I.xeno_data, 10 } }, { 0.55, 0.85, 1, 1 })
an.crafting_categories = { "bd-insight" }
an.fixed_recipe = "bd-insight"
an.crafting_speed = 1
an.energy_usage = "150kW"

-- Portable fab (Artificer keystone): no power, slow, ammo recipes only. Placed by script, not minable.
local fab = table.deepcopy(data.raw["assembling-machine"]["assembling-machine-1"])
fab.name = "bd-portable-fab-machine"
retint(fab, { 0.7, 1, 0.6, 1 })
fab.crafting_categories = { "bd-portable" }
fab.crafting_speed = 0.25
fab.energy_source = { type = "void" }
fab.minable, fab.next_upgrade, fab.fast_replaceable_group = nil, nil, nil
fab.flags = { "placeable-player", "player-creation", "not-blueprintable", "not-deconstructable" }
fab.hidden = true
protos[#protos + 1] = fab

-- Outpost wellhead: a furnace fed with upkeep items (fish, wood, chitin) that outputs Ichor.
local well = table.deepcopy(data.raw.furnace["steel-furnace"])
well.name = mcfg.outpost.wellhead
retint(well, { 0.6, 1, 0.35, 1 })
well.icons, well.icon = { { icon = G .. "icons/fluid/ichor.png", icon_size = 64 } }, nil
well.crafting_categories = { "bd-incubation" }
well.energy_source = { type = "void" }
well.crafting_speed = mcfg.outpost.rate.base
well.result_inventory_size = 0
well.source_inventory_size = 1
well.fluid_boxes = { {
  production_type = "output", volume = 1000,
  pipe_connections = { { flow_direction = "output", direction = defines.direction.south, position = { 0.5, 0.5 } } },
} }
well.minable, well.next_upgrade, well.fast_replaceable_group = nil, nil, nil
well.flags = { "placeable-neutral", "player-creation", "not-blueprintable", "not-deconstructable" }
well.hidden = true
protos[#protos + 1] = well

-- Extraction Link: a linked container; its twin at the lair entrance is the same prototype (made unminable).
local function linked(name, minable, tint)
  local chest = data.raw.container["steel-chest"]
  local l = {
    type = "linked-container", name = name, icons = icons_of(chest, tint),
    flags = { "placeable-player", "player-creation" }, max_health = 400,
    collision_box = chest.collision_box, selection_box = chest.selection_box,
    inventory_size = 32, inventory_type = "normal", gui_mode = "none",
    picture = table.deepcopy(chest.picture), corpse = "steel-chest-remnants",
    open_sound = chest.open_sound, close_sound = chest.close_sound,
  }
  retint(l.picture, tint)
  if minable then l.minable = { mining_time = 0.3, result = name } else l.flags[#l.flags + 1] = "not-deconstructable"; l.hidden = true end
  return l
end
protos[#protos + 1] = linked(mcfg.link.entity, true, { 0.7, 1, 0.55, 1 })
protos[#protos + 1] = { type = "item", name = mcfg.link.entity, icon = G .. "icons/extraction-link.png", icon_size = 64,
                        subgroup = "bd-materials", order = "m[building]-link", stack_size = 10, place_result = mcfg.link.entity }
protos[#protos + 1] = { type = "recipe", name = mcfg.link.entity, enabled = false, energy_required = 10,
  ingredients = { { type = "item", name = I.schematic, amount = 1 }, { type = "item", name = "steel-chest", amount = 2 },
                  { type = "item", name = "advanced-circuit", amount = 10 }, { type = "item", name = I.hive_core, amount = 1 } },
  results = { { type = "item", name = mcfg.link.entity, amount = 1 } } }

data:extend(protos)
