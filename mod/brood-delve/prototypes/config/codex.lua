-- Codex (M8, pure data): kill tiers per species (+dmg against it), pages seen (themes, affixes, bosses).
return {
  tiers = { 25, 100, 500, 2000 },
  dmg_per_tier = 0.02,
  -- species shown in the Codex tab (others are counted too)
  species = { "small-biter", "medium-biter", "big-biter", "behemoth-biter", "small-spitter", "medium-spitter",
              "big-spitter", "behemoth-spitter", "small-worm-turret", "medium-worm-turret", "big-worm-turret",
              "behemoth-worm-turret", "biter-spawner", "spitter-spawner" },
  elite_pattern = "^bd%-(.+)%-elite$",
  adapt_pattern = "^bd%-(.+)%-adapt%-[a-z]+$",
  hall_size = 20,
}
