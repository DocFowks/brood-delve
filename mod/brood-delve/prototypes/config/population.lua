-- Dungeon population, elites, caches and death (pure data, shared by data stage, control stage and tests).
-- Costs are threat units; room_budget = budget.base * tier ^ budget.tier_exp * (1 + depth * budget.per_depth) * role.
return {
  force = "bd-brood",                -- dungeon enemy force: hostile to players, at peace with "enemy"
  evolution_per_tier = 0.08,         -- bd-brood evolution on a dungeon surface (spawners pick units with it), capped at 1

  budget = { base = 10, tier_exp = 1.35, per_depth = 0.08, tolerance = 0.1 },
  roles = { antechamber = 0, generic = 1, key = 1.2, treasure = 0.8, boss = 2.5 },

  -- Placement (tiles). Footprint = half side of the square that must be floor around a spawn.
  edge_clearance = 5,                -- from the room's outer border (doors and corridors cross it)
  footprint = { unit = 0, worm = 2, spawner = 3, turret = 1 },
  spacing = { unit = 0, worm = 6, spawner = 10, turret = 5 }, -- min distance to another static spawn
  pack_radius = 3,
  static_tries = 60,                 -- candidate tiles tried for a worm, spawner, turret or cache
  caps = { spawner = 2, turret = 3, worm = 4 },  -- per room

  -- kind: unit | worm | spawner | turret. pack = {min, max} (units only). ammo = inserted in turrets.
  rosters = {
    biters = {
      { name = "small-biter", cost = 1, min_tier = 1, max_tier = 4, kind = "unit", pack = { 3, 8 }, weight = 3 },
      { name = "medium-biter", cost = 3, min_tier = 3, max_tier = 8, kind = "unit", pack = { 3, 6 }, weight = 3 },
      { name = "big-biter", cost = 8, min_tier = 6, max_tier = 20, kind = "unit", pack = { 3, 5 }, weight = 3 },
      { name = "behemoth-biter", cost = 20, min_tier = 9, max_tier = 20, kind = "unit", pack = { 1, 3 }, weight = 2 },
      { name = "biter-spawner", cost = 12, min_tier = 2, max_tier = 20, kind = "spawner", weight = 0.6 },
    },
    spitters = {
      { name = "small-spitter", cost = 1, min_tier = 1, max_tier = 4, kind = "unit", pack = { 3, 8 }, weight = 3 },
      { name = "medium-spitter", cost = 3, min_tier = 3, max_tier = 8, kind = "unit", pack = { 3, 6 }, weight = 3 },
      { name = "big-spitter", cost = 8, min_tier = 6, max_tier = 20, kind = "unit", pack = { 3, 5 }, weight = 3 },
      { name = "behemoth-spitter", cost = 20, min_tier = 9, max_tier = 20, kind = "unit", pack = { 1, 3 }, weight = 2 },
      { name = "spitter-spawner", cost = 12, min_tier = 2, max_tier = 20, kind = "spawner", weight = 0.6 },
    },
    worms = {
      { name = "small-worm-turret", cost = 4, min_tier = 1, max_tier = 4, kind = "worm", weight = 1 },
      { name = "medium-worm-turret", cost = 8, min_tier = 3, max_tier = 8, kind = "worm", weight = 1 },
      { name = "big-worm-turret", cost = 16, min_tier = 6, max_tier = 20, kind = "worm", weight = 1 },
      { name = "behemoth-worm-turret", cost = 30, min_tier = 9, max_tier = 20, kind = "worm", weight = 1 },
    },
    corrupted = {
      { name = "gun-turret", cost = 6, min_tier = 1, max_tier = 5, kind = "turret", weight = 1,
        ammo = { name = "firearm-magazine", count = 20 } },
      { name = "gun-turret", cost = 9, min_tier = 5, max_tier = 20, kind = "turret", weight = 1,
        ammo = { name = "piercing-rounds-magazine", count = 20 } },
    },
  },
  -- Theme = weighted rosters.
  themes = {
    fungal_warren = { spitters = 3, biters = 1, worms = 0.5 },
    acid_wastes = { spitters = 2, worms = 1.2, biters = 0.5 },
    chitin_depths = { biters = 3, worms = 0.5 },
    crashed_hulk = { biters = 2, corrupted = 1 },
    ember_rift = { biters = 2, spitters = 2, worms = 0.5 },
    flooded_burrows = { biters = 1.5, spitters = 1.5, worms = 0.4 },
  },

  -- Elites: data-stage copies "bd-<base>-elite" of every unit and worm above.
  elite = {
    chance_base = 0.03, chance_per_tier = 0.012, chance_cap = 0.25,
    cost_mult = 3,                   -- an elite spends cost * cost_mult
    hp_mult = 3, scale = 1.15, tint = { 1, 0.55, 0.2, 1 },
    -- 1.1.0: skin per unit family (prototypes/skins.lua); worms and families without a skin keep the vanilla look
    skins = { biter = { name = "chitin-plates", family = "biter" }, spitter = { name = "chitin-plates", family = "spitter" } },
    affixes = {
      shielded = { weight = 1, shield_hp_mult = 1.0, color = { 0.4, 0.8, 1 } },     -- shield = max_health * mult
      vampiric = { weight = 1, leech = 0.5, radius = 10, color = { 0.9, 0.15, 0.25 } }, -- heals self + elites near on hit
      splitter = { weight = 1, count = 2, color = { 0.6, 1, 0.4 } },
      molten = { weight = 1, flames = 3, flame = "fire-flame", color = { 1, 0.45, 0.1 } },
      commander = { weight = 1, radius = 10, period = 120, sticker = "bd-commander-sticker", speed = 1.3,
                    color = { 1, 0.9, 0.3 } },
      blink = { weight = 1, period = 300, distance = 6, color = { 0.6, 0.5, 1 } },          -- short teleport every period
      hoarder = { weight = 0, flee = 12, period = 120, color = { 1, 0.85, 0.2 } },          -- lair affix only: flees, rich drop
    },
    -- splitter children: smallest unit of the same family
    split_into = { biter = "small-biter", spitter = "small-spitter", worm = "small-biter" },
    syllables = { "gra", "vok", "zul", "ith", "mor", "sha", "kre", "tal", "xen", "dra", "uun", "beth", "ska", "ril",
                  "ost", "yag", "nek", "thra" },
    name_syllables = { 2, 3 },
  },

  -- Caches (Brood Cache entities), satchel, death.
  caches = { generic_chance = 0.15, treasure = 1, boss = 1, entity = "bd-brood-cache" },
  satchel = { slots = 40, overflow_chest = "wooden-chest" },
  echo = { entity = "bd-echo-cache", grow_slots = 10 },

  -- Runtime.
  trigger_period = 30,
  trigger_margin = 2,                -- tiles inside the room rectangle
  spawn_per_tick = 20,
}
