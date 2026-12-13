-- M7 materials (items, Ichor fluid, dungeon resources), recipes, mutagens and technologies.
-- Only new recipes: no vanilla recipe is changed. Technologies cost vanilla science packs only.
local mcfg = require("prototypes.config.materials")
local mut = require("prototypes.config.mutagens")
local G = "__brood-delve__/graphics/"
local I = mcfg.items

local protos = {
  { type = "item-subgroup", name = "bd-materials", group = "intermediate-products", order = "z[brood-delve]-a" },
  { type = "item-subgroup", name = "bd-mutagens", group = "combat", order = "z[brood-delve]" },
  { type = "recipe-category", name = "bd-incubation" },
  { type = "recipe-category", name = "bd-insight" },
  { type = "recipe-category", name = "bd-portable" },
}

local function item(name, icon, order, extra)
  local t = { type = "item", name = name, icon = G .. "icons/" .. icon .. ".png", icon_size = 64,
              stack_size = 100, subgroup = "bd-materials", order = order }
  for k, v in pairs(extra or {}) do t[k] = v end
  protos[#protos + 1] = t
end

local function ing(list)
  local out = {}
  for _, e in ipairs(list) do
    out[#out + 1] = { type = e.fluid and "fluid" or "item", name = e.fluid or e[1], amount = e[2] or e.amount }
  end
  return out
end

local function recipe(name, ingredients, results, extra)
  local t = { type = "recipe", name = name, enabled = false, energy_required = 2,
              ingredients = ing(ingredients), results = ing(results) }
  for k, v in pairs(extra or {}) do t[k] = v end
  -- Factorio 2.1: `category` became the `categories` list
  if t.category then t.categories, t.category = { t.category }, nil end
  protos[#protos + 1] = t
end

-- Items ------------------------------------------------------------------------------------------
item(I.chitin, "chitin", "a[chitin]")
item(I.chitin_plate, "chitin-plate", "b[chitin-plate]")
item(I.hive_ore, "hive-ore", "c[hive-ore]", { stack_size = 50 })
item(I.xeno_sample, "xeno-sample", "d[xeno-sample]", { stack_size = 50 })
item(I.xeno_data, "xeno-data", "e[xeno-data]", { stack_size = 50 })
item(I.hive_core, "hive-core", "f[hive-core]", { stack_size = 20 })
item(I.schematic, "schematic", "g[schematic]", { stack_size = 10 })
item(I.ichor_cell, "ichor-cell", "h[ichor-cell]", { stack_size = 20, fuel_categories = { "chemical" }, fuel_value = "12MJ",
  fuel_acceleration_multiplier = 1.3, fuel_top_speed_multiplier = 1.1 })
item(I.spark, "xeno-data", "z[spark]", { hidden = true, stack_size = 1000 })

protos[#protos + 1] = {
  type = "fluid", name = I.ichor, icon = G .. "icons/fluid/ichor.png", icon_size = 64,
  default_temperature = 15, base_color = { 0.55, 0.85, 0.2 }, flow_color = { 0.75, 1, 0.35 },
  fuel_value = "1MJ", order = "z[bd-ichor]",
}

-- Dungeon resources: the ichor vent (pumpjack) and hive ore (any drill). No autoplace: dungeons only.
local vent = table.deepcopy(data.raw.resource["crude-oil"])
vent.name = "bd-ichor-vent"
vent.autoplace = nil
vent.minable.results = { { type = "fluid", name = I.ichor, amount_min = 10, amount_max = 10 } }
vent.map_color = { 0.5, 0.85, 0.2 }
vent.icon, vent.icon_size, vent.icons = G .. "icons/fluid/ichor.png", 64, nil
protos[#protos + 1] = vent

local ore = table.deepcopy(data.raw.resource["iron-ore"])
ore.name = I.hive_ore
ore.autoplace = nil
ore.minable.result, ore.minable.results = I.hive_ore, nil
ore.map_color = { 0.6, 0.3, 0.75 }
ore.icon, ore.icon_size, ore.icons = G .. "icons/hive-ore.png", 64, nil
ore.stages.sheet.tint = { 0.8, 0.5, 1, 1 }
protos[#protos + 1] = ore

-- Acid magazine: piercing rounds plus acid damage.
local acid = table.deepcopy(data.raw.ammo["piercing-rounds-magazine"])
acid.name = I.acid_magazine
acid.icon, acid.icon_size, acid.icons = G .. "icons/acid-magazine.png", 64, nil
acid.order = "a[basic-clips]-b2[acid-magazine]"
local te = acid.ammo_type.action[1] and acid.ammo_type.action[1].action_delivery or acid.ammo_type.action.action_delivery
te = te[1] or te
table.insert(te.target_effects, { type = "damage", damage = { amount = 6, type = "acid" } })
protos[#protos + 1] = acid

-- Bio-modules: stronger than vanilla, more pollution (they attract attacks).
local bio = {
  { n = 1, base = "speed-module-2", effect = { speed = 0.45, consumption = 0.6, pollution = 0.5 } },
  { n = 2, base = "productivity-module-2", effect = { productivity = 0.07, consumption = 0.7, pollution = 0.8, speed = -0.1 } },
  { n = 3, base = "efficiency-module-3", effect = { consumption = -0.6, speed = 0.15, pollution = 0.5 } },
}
for _, b in ipairs(bio) do
  local m = table.deepcopy(data.raw.module[b.base])
  m.name = "bd-bio-module-" .. b.n
  m.effect = b.effect
  m.order = "z[bd-bio]-" .. b.n
  m.icons = { { icon = m.icon, icon_size = m.icon_size or 64, tint = { 0.6, 1, 0.45, 1 } } }
  m.icon = nil
  protos[#protos + 1] = m
end

-- Mutagens: capsules eaten like raw fish (no healing); the effect is applied by script.
local fish = data.raw.capsule["raw-fish"]
for i, m in ipairs(mut.list) do
  local c = table.deepcopy(fish)
  c.name = m.item
  c.icon, c.icon_size, c.icons = G .. "icons/" .. (m.icon or "mutagen-vial") .. ".png", 64, nil
  if m.tint then c.icons = { { icon = c.icon, icon_size = 64, tint = m.tint } }; c.icon = nil end
  c.subgroup, c.order, c.stack_size = "bd-mutagens", "a[mutagen]-" .. i, 20
  local delivery = c.capsule_action.attack_parameters.ammo_type.action.action_delivery
  local keep = {}
  for _, e in ipairs(delivery.target_effects or {}) do if e.type ~= "damage" then keep[#keep + 1] = e end end
  delivery.target_effects = keep
  c.capsule_action.attack_parameters.cooldown = 60
  protos[#protos + 1] = c
  recipe(m.item, m.ingredients, { { m.item, 1 } }, { category = "crafting-with-fluid", energy_required = 4 })
end

-- Recipes ----------------------------------------------------------------------------------------
recipe(I.chitin_plate, { { I.chitin, 5 }, { "steel-plate", 1 } }, { { I.chitin_plate, 2 } })
recipe("bd-chitin-plate-from-ore", { { I.hive_ore, 2 } }, { { I.chitin_plate, 1 } },
  { category = "smelting", energy_required = 6.4, icon = G .. "icons/chitin-plate.png", icon_size = 64 })
recipe(I.ichor_cell, { { fluid = I.ichor, amount = 50 }, { "iron-plate", 1 } }, { { I.ichor_cell, 1 } },
  { category = "crafting-with-fluid", energy_required = 4 })
recipe(I.xeno_data, { { I.xeno_sample, 2 }, { "electronic-circuit", 1 } }, { { I.xeno_data, 1 } }, { energy_required = 5 })
recipe("bd-catalysed-plastic", { { fluid = I.ichor, amount = 20 }, { "coal", 1 } }, { { "plastic-bar", 3 } },
  { category = "chemistry", energy_required = 1, icon = "__brood-delve__/graphics/icons/catalysed-plastic.png",
    subgroup = "bd-materials", order = "x[catalysed-plastic]" })
recipe(I.acid_magazine, { { "piercing-rounds-magazine", 1 }, { I.chitin_plate, 1 }, { fluid = I.ichor, amount = 10 } },
  { { I.acid_magazine, 1 } }, { category = "crafting-with-fluid", energy_required = 3 })
recipe("bd-bio-module-1", { { "speed-module-2", 1 }, { I.xeno_data, 5 } }, { { "bd-bio-module-1", 1 } }, { energy_required = 30 })
recipe("bd-bio-module-2", { { "productivity-module-2", 1 }, { I.xeno_data, 5 } }, { { "bd-bio-module-2", 1 } }, { energy_required = 30 })
recipe("bd-bio-module-3", { { "efficiency-module-3", 1 }, { I.xeno_data, 10 }, { I.hive_core, 1 } }, { { "bd-bio-module-3", 1 } },
  { energy_required = 60 })
-- Ichor from upkeep (incubator, outpost wellhead): the wellhead is a furnace and picks the recipe by its input.
-- Enabled from the start (furnaces only use enabled recipes); only those two machines have the category.
recipe("bd-ichor-from-fish", { { "raw-fish", 1 } }, { { fluid = I.ichor, amount = 40 } },
  { category = "bd-incubation", enabled = true, energy_required = 4, icon = G .. "icons/fluid/ichor.png", icon_size = 64, subgroup = "bd-materials", order = "y[a]" })
recipe("bd-ichor-from-wood", { { "wood", 2 } }, { { fluid = I.ichor, amount = 30 } },
  { category = "bd-incubation", enabled = true, energy_required = 4, icon = G .. "icons/fluid/ichor.png", icon_size = 64, subgroup = "bd-materials", order = "y[b]" })
recipe("bd-ichor-from-chitin", { { I.chitin, 1 } }, { { fluid = I.ichor, amount = 20 } },
  { category = "bd-incubation", enabled = true, energy_required = 2, icon = G .. "icons/fluid/ichor.png", icon_size = 64, subgroup = "bd-materials", order = "y[c]" })
recipe("bd-insight", { { I.xeno_data, 1 } }, { { I.spark, 1 } },
  { category = "bd-insight", energy_required = 10, hidden = true, enabled = true })
-- Portable fab (Artificer keystone): ammo only, slow, no power.
for _, a in ipairs({ { "firearm-magazine", { { "iron-plate", 4 } } },
                     { "piercing-rounds-magazine", { { "firearm-magazine", 1 }, { "steel-plate", 1 }, { "copper-plate", 5 } } },
                     { "shotgun-shell", { { "copper-plate", 2 }, { "iron-plate", 2 } } } }) do
  recipe("bd-portable-" .. a[1], a[2], { { a[1], 1 } }, { category = "bd-portable", enabled = true,
    hide_from_player_crafting = true, energy_required = 1 })
end
item("bd-portable-fab", "extraction-link", "z[portable-fab]", { type = "capsule", stack_size = 1, subgroup = "bd-mutagens",
  capsule_action = table.deepcopy(fish.capsule_action) })
do
  local pf = protos[#protos]
  pf.icon, pf.icons = "__brood-delve__/graphics/icons/portable-fab.png", nil
  local d = pf.capsule_action.attack_parameters.ammo_type.action.action_delivery
  local keep = {}
  for _, e in ipairs(d.target_effects or {}) do if e.type ~= "damage" then keep[#keep + 1] = e end end
  d.target_effects = keep
end
recipe("bd-portable-fab", { { "assembling-machine-1", 1 }, { I.chitin_plate, 10 } }, { { "bd-portable-fab", 1 } },
  { energy_required = 10 })

-- Technologies ------------------------------------------------------------------------------------
local P = { a = { "automation-science-pack", 1 }, l = { "logistic-science-pack", 1 }, m = { "military-science-pack", 1 },
            c = { "chemical-science-pack", 1 }, p = { "production-science-pack", 1 } }
local function tech(name, icon, prereq, recipes, count, packs)
  local effects = {}
  for _, r in ipairs(recipes) do effects[#effects + 1] = { type = "unlock-recipe", recipe = r } end
  local ingredients = {}
  for _, k in ipairs(packs) do ingredients[#ingredients + 1] = P[k] end
  local t = { type = "technology", name = name, prerequisites = prereq, effects = effects,
              unit = { count = count, time = 30, ingredients = ingredients } }
  if icon:match("^__") then t.icon, t.icon_size = icon, 64 else t.icon, t.icon_size = G .. "technology/" .. icon .. ".png", 256 end
  protos[#protos + 1] = t
end
local M = {}
for _, m in ipairs(mut.list) do M[#M + 1] = m.item end
tech("bd-chitin-processing", "chitin-processing", { "steel-processing" },
  { I.chitin_plate, "bd-chitin-wall-player", I.ichor_cell }, 75, { "a" })
tech("bd-xenobiology", G .. "icons/xeno-data.png", { "bd-chitin-processing", "logistic-science-pack" },
  { I.xeno_data, "bd-xeno-analyzer", "bd-portable-fab", table.unpack(M) }, 150, { "a", "l" })
tech("bd-acid-weaponry", "acid-weaponry", { "bd-chitin-processing", "military-2" },
  { I.acid_magazine, "bd-acid-sprayer" }, 150, { "a", "l", "m" })
tech("bd-hive-engineering", G .. "icons/hive-core.png", { "bd-xenobiology", "oil-processing" },
  { "bd-brood-incubator", "bd-ichor-generator", "bd-catalysed-plastic", "bd-extraction-link" }, 200, { "a", "l", "c" })
tech("bd-bio-modules", "bio-modules", { "bd-hive-engineering", "modules" }, { "bd-bio-module-1", "bd-bio-module-2" }, 250, { "a", "l", "c" })
tech("bd-symbiotic-module", "bio-modules", { "bd-bio-modules", "production-science-pack" }, { "bd-bio-module-3" }, 400, { "a", "l", "c", "p" })
tech("bd-hive-drill", G .. "icons/hive-ore.png", { "bd-hive-engineering", "advanced-material-processing" },
  { "bd-hive-drill", "bd-chitin-plate-from-ore" }, 250, { "a", "l", "c" })
tech("bd-pheromone-beacon", G .. "icons/xeno-sample.png", { "bd-hive-engineering" }, { "bd-pheromone-beacon" }, 200, { "a", "l", "c" })

data:extend(protos)
