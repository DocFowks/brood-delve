-- Incursions (M8, pure data): raging lairs send a war party to the nearest player structure every
-- bd-incursion-interval-minutes (setting bd-enable-incursions).
return {
  units_base = 4,
  units_per_tier = 2,
  units_max = 40,
  search_radius = 600,     -- no target this close: no Incursion
  attack_radius = 16,
  spawn_radius = 12,
  speaker_mult = 0.5,      -- Hive Speaker keystone in the force: smaller Incursions
  outpost_bonus = 0.5,     -- Hive Speaker: wellheads give this much more Ichor
  speaker_radius = 30,     -- Hive Speaker: lair guards ignore the player this close to an entrance
  roster = {
    { name = "small-biter", min_tier = 1, max_tier = 4 },
    { name = "small-spitter", min_tier = 2, max_tier = 5 },
    { name = "medium-biter", min_tier = 3, max_tier = 8 },
    { name = "medium-spitter", min_tier = 4, max_tier = 9 },
    { name = "big-biter", min_tier = 6, max_tier = 20 },
    { name = "big-spitter", min_tier = 7, max_tier = 20 },
    { name = "behemoth-biter", min_tier = 9, max_tier = 20 },
    { name = "behemoth-spitter", min_tier = 10, max_tier = 20 },
  },
}
