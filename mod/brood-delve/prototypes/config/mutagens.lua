-- Mutagens (M7, pure data): capsules eaten like fish; the effect is applied by script for `ticks`
-- (x (1 + duration_per_rank * Mutagenesis rank)). effects use the talent format (mod / dmg / val / flag).
-- talent = Mutagenesis rank needed to use it (0 = everyone). action = reveal (the dungeon map) | mask (short
-- pheromone mask, no talent needed).
return {
  duration_per_rank = 0.2,
  bonus_per_rank = 0.5,      -- Mutagenesis: craft result x (1 + bonus_per_rank * rank)
  list = {
    { id = "haste", item = "bd-mutagen-haste", icon = "mutagen-vial", tint = { 0.5, 0.9, 1, 1 }, ticks = 3600, talent = 0,
      ingredients = { { "bd-chitin", 3 }, { fluid = "bd-ichor", amount = 10 } },
      effects = { { type = "mod", mod = "character_running_speed_modifier", v = 0.4 } } },
    { id = "regen", item = "bd-mutagen-regen", icon = "mutagen-vial", tint = { 0.5, 1, 0.5, 1 }, ticks = 1800, talent = 0,
      ingredients = { { "bd-chitin", 3 }, { "raw-fish", 1 }, { fluid = "bd-ichor", amount = 10 } },
      effects = { { type = "val", key = "regen", v = 0.02 } } },
    { id = "carapace", item = "bd-mutagen-carapace", icon = "mutagen-vial", tint = { 0.75, 0.6, 1, 1 }, ticks = 2700, talent = 1,
      ingredients = { { "bd-chitin-plate", 2 }, { "bd-xeno-sample", 1 }, { fluid = "bd-ichor", amount = 20 } },
      effects = { { type = "val", key = "damage_reduction", v = 0.3 } } },
    { id = "sight", item = "bd-mutagen-sight", icon = "mutagen-vial", tint = { 1, 0.9, 0.4, 1 }, ticks = 60, talent = 1,
      ingredients = { { "bd-xeno-sample", 1 }, { fluid = "bd-ichor", amount = 20 } },
      action = "reveal", effects = {} },
    { id = "acidwalk", item = "bd-mutagen-acidwalk", icon = "mutagen-vial", tint = { 0.6, 1, 0.2, 1 }, ticks = 1800, talent = 2,
      ingredients = { { "bd-chitin-plate", 2 }, { "bd-xeno-sample", 2 }, { fluid = "bd-ichor", amount = 30 } },
      effects = { { type = "flag", key = "acid_immune" } } },
    { id = "oblivion", item = "bd-mutagen-oblivion", icon = "mutagen-oblivion", ticks = 900, talent = 3,
      ingredients = { { "bd-xeno-data", 1 }, { "bd-hive-core", 1 }, { fluid = "bd-ichor", amount = 40 } },
      action = "mask", effects = {} },
  },
}
