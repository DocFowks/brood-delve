-- Relic items (item-with-tags), Resonant Dust, the Relic Forge (container with its own panel), its
-- recipe and technology, and the GUI sprites of talents, trees and sets.
local cfg = require("prototypes.config.relics")
local tcfg = require("prototypes.config.talents")
local G = "__brood-delve__/graphics/"

local protos = {
  { type = "item-subgroup", name = "bd-relics", group = "intermediate-products", order = "z[brood-delve]" },
}

for i, b in ipairs(cfg.bases) do
  protos[#protos + 1] = {
    type = "item-with-tags", name = b.item, icon = G .. "icons/relics/relic-" .. b.id .. ".png", icon_size = 64,
    stack_size = 1, subgroup = "bd-relics", order = "a[relic]-" .. i,
  }
end

protos[#protos + 1] = {
  type = "item", name = cfg.dust, icon = G .. "icons/resonant-dust.png", icon_size = 64,
  stack_size = 200, subgroup = "bd-relics", order = "b[dust]",
}

-- Relic Forge: a one-slot container (the relic to work on), with its own sprite (1.0.1).
local FORGE = "__brood-delve__/graphics/entity/relic-forge/relic-forge"
local FORGE_ICON = "__brood-delve__/graphics/icons/relic-forge.png"
protos[#protos + 1] = {
  type = "item", name = cfg.forge, icon = FORGE_ICON,
  stack_size = 10, subgroup = "bd-relics", order = "c[forge]", place_result = cfg.forge,
}
protos[#protos + 1] = {
  type = "container", name = cfg.forge, icon = FORGE_ICON,
  flags = { "placeable-player", "player-creation" }, minable = { mining_time = 0.3, result = cfg.forge },
  max_health = 400, corpse = "assembling-machine-2-remnants", inventory_size = 1, inventory_type = "normal",
  collision_box = { { -1.2, -1.2 }, { 1.2, 1.2 } }, selection_box = { { -1.5, -1.5 }, { 1.5, 1.5 } },
  picture = { layers = {
    util.sprite_load(FORGE, { priority = "high", scale = 0.5 }),
    util.sprite_load(FORGE .. "-shadow", { priority = "high", scale = 0.5, draw_as_shadow = true }),
    util.sprite_load(FORGE .. "-glow", { priority = "high", scale = 0.5, draw_as_glow = true, blend_mode = "additive" }),
  } },
  open_sound = { filename = "__base__/sound/machine-open.ogg", volume = 0.5 },
  close_sound = { filename = "__base__/sound/machine-close.ogg", volume = 0.5 },
}
protos[#protos + 1] = {
  type = "recipe", name = cfg.forge, enabled = false, energy_required = 10,
  ingredients = { { type = "item", name = "steel-plate", amount = 20 }, { type = "item", name = "electronic-circuit", amount = 10 },
                  { type = "item", name = "iron-gear-wheel", amount = 10 } },
  results = { { type = "item", name = cfg.forge, amount = 1 } },
}
protos[#protos + 1] = {
  type = "technology", name = "bd-relic-forging", icon = G .. "technology/relic-forging.png", icon_size = 256,
  prerequisites = { "logistic-science-pack" },
  effects = { { type = "unlock-recipe", recipe = cfg.forge } },
  unit = { count = 100, time = 30, ingredients = { { "automation-science-pack", 1 }, { "logistic-science-pack", 1 } } },
}

-- GUI sprites: talents (graphics/gui/talents/<tree>/<file>.png), tree emblems, sets.
for _, n in ipairs(tcfg.nodes) do
  local file = n.id:gsub("_", "-")
  if n.row == "keystone" then file = "keystone-" .. file end
  protos[#protos + 1] = { type = "sprite", name = "bd-talent-" .. n.id, filename = G .. "gui/talents/" .. n.tree .. "/" .. file .. ".png",
                          size = 64, flags = { "gui-icon" } }
end
for _, tree in ipairs(tcfg.trees) do
  protos[#protos + 1] = { type = "sprite", name = "bd-tree-" .. tree, filename = G .. "gui/talents/" .. tree .. "/emblem.png",
                          size = 128, scale = 0.5, flags = { "gui-icon" } }
end
for _, s in ipairs(cfg.sets) do
  protos[#protos + 1] = { type = "sprite", name = "bd-set-" .. s.id, filename = G .. "gui/sets/set-" .. s.emblem .. ".png",
                          size = 64, flags = { "gui-icon" } }
end

data:extend(protos)
