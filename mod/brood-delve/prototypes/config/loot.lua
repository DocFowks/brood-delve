-- Brood Cache loot (M3: vanilla items only). Pure data.
-- entry = { item, count = {min, max}, weight, min_tier, max_tier, themes? (set of theme ids) }
-- count is multiplied by (1 + tier * count_per_tier) and by the bd-loot-multiplier setting (floor, at least 1).
local loot = {
  rolls = 3,                 -- entries drawn by a cache
  major_rolls = 3,           -- multiplier on rolls for a major cache (boss room)
  count_per_tier = 0.15,
  entries = {
    { item = "iron-plate", count = { 20, 60 }, weight = 4, min_tier = 1, max_tier = 6 },
    { item = "copper-plate", count = { 20, 60 }, weight = 4, min_tier = 1, max_tier = 6 },
    { item = "steel-plate", count = { 10, 30 }, weight = 3, min_tier = 2, max_tier = 20 },
    { item = "electronic-circuit", count = { 10, 40 }, weight = 3, min_tier = 1, max_tier = 10 },
    { item = "advanced-circuit", count = { 5, 20 }, weight = 2, min_tier = 4, max_tier = 20 },
    { item = "processing-unit", count = { 2, 10 }, weight = 1, min_tier = 8, max_tier = 20 },
    { item = "firearm-magazine", count = { 20, 50 }, weight = 3, min_tier = 1, max_tier = 4 },
    { item = "piercing-rounds-magazine", count = { 10, 40 }, weight = 3, min_tier = 3, max_tier = 20 },
    { item = "uranium-rounds-magazine", count = { 10, 30 }, weight = 1, min_tier = 9, max_tier = 20 },
    { item = "grenade", count = { 5, 20 }, weight = 2, min_tier = 2, max_tier = 20 },
    { item = "poison-capsule", count = { 3, 10 }, weight = 1, min_tier = 4, max_tier = 20,
      themes = { fungal_warren = true, acid_wastes = true } },
    { item = "flamethrower-ammo", count = { 5, 20 }, weight = 1, min_tier = 5, max_tier = 20,
      themes = { ember_rift = true } },
    { item = "repair-pack", count = { 5, 20 }, weight = 2, min_tier = 1, max_tier = 20,
      themes = { crashed_hulk = true } },
    { item = "solar-panel", count = { 2, 8 }, weight = 1, min_tier = 3, max_tier = 20, themes = { crashed_hulk = true } },
    { item = "raw-fish", count = { 5, 15 }, weight = 2, min_tier = 1, max_tier = 20, themes = { flooded_burrows = true } },
    { item = "speed-module", count = { 1, 3 }, weight = 1, min_tier = 6, max_tier = 20 },
    { item = "productivity-module", count = { 1, 3 }, weight = 1, min_tier = 6, max_tier = 20 },
    { item = "efficiency-module", count = { 1, 3 }, weight = 1, min_tier = 6, max_tier = 20 },
  },
}

-- M7 materials (config/materials.lua) join the same table.
for _, e in ipairs(require("prototypes.config.materials").loot) do loot.entries[#loot.entries + 1] = e end
-- Signature weapons W1 (config/weapons.lua): ammunition.
for _, e in ipairs(require("prototypes.config.weapons").loot) do loot.entries[#loot.entries + 1] = e end

return loot
