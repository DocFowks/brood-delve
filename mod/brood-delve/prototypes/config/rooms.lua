-- Room archetypes (pure data, shared by tests and game). Each room of the layout gets one archetype per
-- run (run seed), chosen among those allowed for its graph role. Fields:
--   roles = { role = true }, weight, min_tier, max (per run), crossing (room with >= 2 neighbours only),
--   convex (rect or ellipse shape only), budget (x room budget), caches = { n, major, kind },
--   kinds = { kind = weight multiplier }, min_kind = { kind = n }, caps = { kind = n } (population),
--   waves, wave_gap (ticks), plus the archetype's own parameters.
-- M6b adds lock_chamber and power_gate (key role), M6c adds shrine (treasure role).
return {
  archetypes = {
    antechamber = { roles = { antechamber = true }, weight = 1 },
    boss_chamber = { roles = { boss = true }, weight = 1 },

    swarm_hall = { roles = { generic = true, key = true }, weight = 3, min_tier = 1, budget = 1.3, waves = 3,
                   wave_gap = 1200, seal_max = 2700 },
    hatchery = { roles = { generic = true, key = true }, weight = 2, min_tier = 2, kinds = { spawner = 6 },
                 min_kind = { spawner = 2 }, caps = { spawner = 3 }, spacing = { spawner = 5 }, footprint = { spawner = 2 }, convex = true },
    worm_pit = { roles = { generic = true, key = true }, weight = 2, min_tier = 1, kinds = { worm = 5 },
                 caps = { worm = 6 }, cover = { count = { 4, 8 }, name = "huge-rock", clearance = 3 } },
    ore_vein = { roles = { generic = true, key = true }, weight = 1.5, min_tier = 1, budget = 0.6,
                 ores = { "iron-ore", "copper-ore", "coal", "stone" }, radius = { 5, 8 },
                 amount = { base = 1500, per_tier = 900 }, wave = { period = 3600, units = 6, radius = 14 } },
    ichor_well = { roles = { generic = true, key = true }, weight = 1, min_tier = 4, budget = 0.6,
                   fluid = "bd-ichor-vent", wells = { 2, 4 }, amount = { base = 300000, per_tier = 60000 }, well_spacing = 4 },
    acid_lake = { roles = { generic = true, key = true }, weight = 1.5, min_tier = 2, crossing = true, convex = true,
                  budget = 0.5, deep = "water-green", ford = "water-shallow", ford_width = 3, shore = 7,
                  dps = { base = 6, per_tier = 2 }, period = 30 },
    gauntlet = { roles = { generic = true, key = true }, weight = 1, min_tier = 3, crossing = true, budget = 0.4,
                 mines = { base = 6, per_tier = 1, max = 20 }, mine = "land-mine",
                 vents = { count = { 2, 4 }, period = 180, radius = 2, flame = "fire-flame", range = 8 },
                 slow = { count = { 1, 3 }, radius = 3, sticker = "slowdown-sticker" }, clearance = 3 },

    -- key room of the critical path (M6b): solving it opens the hive door on the lock corridor
    lock_chamber = { roles = { key = true }, key_only = true, weight = 1, min_tier = 1, budget = 0.8,
                     caches = { n = 1, kind = "lock" } },
    power_gate = { roles = { key = true }, key_only = true, weight = 1, min_tier = 1, budget = 1.0 },

    treasure_vault = { roles = { treasure = true }, weight = 3, min_tier = 1, caches = { n = 1, major = true },
                       trapped_chance = 0.5, budget_guarded = 1.2, budget_trapped = 0.3 },
    wreck_vault = { roles = { treasure = true }, weight = 2, min_tier = 1, budget = 0.7,
                    wrecks = { count = { 3, 6 }, names = { "crash-site-spaceship-wreck-medium-1",
                      "crash-site-spaceship-wreck-medium-2", "crash-site-spaceship-wreck-medium-3",
                      "crash-site-spaceship-wreck-big-1", "crash-site-spaceship-wreck-big-2" }, spacing = 6,
                      loot = { { item = "iron-plate", count = { 10, 30 } }, { item = "iron-gear-wheel", count = { 5, 15 } },
                               { item = "copper-cable", count = { 10, 30 } }, { item = "electronic-circuit", count = { 2, 8 }, min_tier = 3 } } } },
    secret = { roles = { treasure = true }, weight = 1, min_tier = 2, budget = 0.5, caches = { n = 1, major = true },
               wall = "bd-chitin-wall" },
    rest_nest = { roles = { treasure = true }, weight = 1, min_tier = 1, max = 1, budget = 0,
                  heal = 0.02, period = 60, caches = { n = 1, kind = "ammo" } },
    shrine = { roles = { treasure = true }, weight = 1, min_tier = 2, max = 1, budget = 0.3 },
    merchant = { roles = { treasure = true }, weight = 1, min_tier = 3, max = 1, budget = 0, entity = "market",
                 offers = 6 },
  },

  -- Archetype weight multipliers per theme (missing = 1, 0 = forbidden).
  themes = {
    fungal_warren = { hatchery = 1.3 },
    acid_wastes = { acid_lake = 2, worm_pit = 1.3 },
    chitin_depths = { hatchery = 1.5, swarm_hall = 1.2 },
    crashed_hulk = { wreck_vault = 2.5, ore_vein = 1.3 },
    ember_rift = { gauntlet = 1.5, swarm_hall = 1.2 },
    flooded_burrows = { acid_lake = 0, ichor_well = 1.5 },
  },
  attempts = 5,                       -- assignment attempts before falling back to plain archetypes
  fallback = { generic = "swarm_hall", key = "power_gate", treasure = "treasure_vault" },

  -- Cache contents by kind (not the loot tables): count = { min, max } scaled by tier.
  cache_kinds = {
    lock = { { item = "constant-combinator", count = { 1, 1 } }, { item = "small-electric-pole", count = { 2, 4 } } },
    ammo = { { item = "firearm-magazine", count = { 20, 40 }, max_tier = 4 },
             { item = "piercing-rounds-magazine", count = { 15, 30 }, min_tier = 3 },
             { item = "grenade", count = { 5, 10 }, min_tier = 2 },
             { item = "repair-pack", count = { 5, 10 } } },
  },
  coins = { per_tier = 4, major_mult = 3, item = "coin" },

  -- Merchant offers: price in coins = round(base * (1 + per_tier * tier)); seeded pick of `offers`.
  market = {
    { item = "firearm-magazine", count = 20, price = 6 },
    { item = "piercing-rounds-magazine", count = 10, price = 12, min_tier = 3 },
    { item = "uranium-rounds-magazine", count = 10, price = 40, min_tier = 8 },
    { item = "grenade", count = 10, price = 15 },
    { item = "cluster-grenade", count = 5, price = 40, min_tier = 6 },
    { item = "poison-capsule", count = 5, price = 20, min_tier = 3 },
    { item = "slowdown-capsule", count = 5, price = 10, min_tier = 2 },
    { item = "defender-capsule", count = 5, price = 25, min_tier = 3 },
    { item = "repair-pack", count = 10, price = 8 },
    { item = "raw-fish", count = 10, price = 6 },
    { item = "landfill", count = 20, price = 10, min_tier = 2 },
    { item = "land-mine", count = 10, price = 15, min_tier = 4 },
    { item = "flamethrower-ammo", count = 10, price = 20, min_tier = 5 },
    { item = "rocket", count = 10, price = 30, min_tier = 6 },
  },
  market_per_tier = 0.15,
  market_label = { 0.8, 1, 0.5 },

  -- Doors (bd-hive-door, a gate) and secret walls: a row across the corridor, at `inset` tiles inside the
  -- room (0 = the room's border tile, where the corridor is narrowest: 97 % of rows reach the void on both
  -- sides, against 70 % at inset 1), carried on both sides to the cave edge (out-of-map tile or rock) by wall
  -- segments (`wall` for a door row, the chitin wall itself for a secret one), at most `edge_max` tiles; no
  -- edge within reach = no extension on that side.
  door = { entity = "bd-hive-door", wall = "bd-hive-wall", inset = 0, edge_max = 12 },
  wall = { inset = 0 },
  trapsense = { radius = { 8, 14, 20 }, period = 60, mine_color = { 1, 0.2, 0.2, 0.6 }, wall_color = { 0.9, 0.6, 1, 0.7 } },
}
