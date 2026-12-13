-- M7 base-game rewards (pure data): materials, drops, claim / purge, Insight, Extraction Link, force bonuses.
return {
  items = {
    chitin = "bd-chitin", chitin_plate = "bd-chitin-plate", ichor = "bd-ichor", ichor_cell = "bd-ichor-cell",
    xeno_sample = "bd-xeno-sample", xeno_data = "bd-xeno-data", hive_core = "bd-hive-core", hive_ore = "bd-hive-ore",
    schematic = "bd-schematic", acid_magazine = "bd-acid-magazine", spark = "bd-insight-spark",
  },
  -- kills in dungeons: chitin chance per kill (x (1 + harvest per rank)), samples from elites
  drops = {
    chitin = { chance = 0.25, count = { 1, 3 }, per_tier = 0.1 },
    sample = { elite_chance = 0.5, harvest_rank3 = 1 },
    harvest_per_rank = 0.5,
    boss_hive_core = 1,     -- every party member, into the satchel
  },
  -- major caches: schematic chance, guaranteed after `pity` major caches without one (per force)
  schematic = { chance = 0.2, pity = 4 },
  -- materials added to the Brood Cache table (merged into config/loot.lua entries)
  loot = {
    { item = "bd-chitin", count = { 5, 15 }, weight = 3, min_tier = 1, max_tier = 20 },
    { item = "bd-xeno-sample", count = { 1, 4 }, weight = 2, min_tier = 3, max_tier = 20 },
    { item = "bd-hive-core", count = { 1, 1 }, weight = 0.3, min_tier = 6, max_tier = 20 },
    { item = "bd-chitin-plate", count = { 5, 12 }, weight = 1, min_tier = 4, max_tier = 20,
      themes = { chitin_depths = true } },
    { item = "bd-ichor-cell", count = { 2, 6 }, weight = 1, min_tier = 4, max_tier = 20,
      themes = { flooded_burrows = true, ember_rift = true } },
  },
  -- dungeon resources: ichor wells pump ichor, a quarter of ore veins (tier >= 5) are hive ore
  ichor_well_fluid = "bd-ichor",
  hive_ore = { min_tier = 5, share = 0.25 },
  -- claim / purge
  outpost = {
    wellhead = "bd-ichor-wellhead",
    poll = 300,                       -- ticks between upkeep checks
    rate = { base = 1, per_tier = 0.15 }, -- crafting speed of the wellhead
  },
  purge = { loot_mult = 2.0, radius = 64, evo_per_tier = 0.01, evo_cap_per_hour = 0.1, evo_window = 60 * 60 * 60, chest = "steel-chest" },
  -- Insight: sparks taken out of the analyzers, each worth `spark_units` research units, capped per hour
  insight = { analyzer = "bd-xeno-analyzer", poll = 60, spark_units = 5, window = 60 * 60 * 60 },
  -- Extraction Link
  -- both ends are the same prototype (linked containers only share between one prototype); the entrance one is
  -- made unminable and indestructible by script
  link = { entity = "bd-extraction-link", offset = { 4, 0 } },
  -- pheromone beacon: pollution removed around it
  beacon = { entity = "bd-pheromone-beacon", poll = 120, amount = 40, radius_chunks = 1 },
  -- force bonuses (permanent, capped)
  force_bonuses = {
    purge = {
      { key = "mining_drill_productivity_bonus", step = 0.02, cap = 0.2 },
      { key = "laboratory_speed_modifier", step = 0.03, cap = 0.3 },
    },
    boss = {
      { key = "character_health_bonus", step = 10, cap = 150 },
    },
  },
}
