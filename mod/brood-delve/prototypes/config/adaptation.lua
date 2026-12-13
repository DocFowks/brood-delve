-- Hive adaptation (M8, pure data): damage dealt by players to dungeon creatures, per type, decays every minute;
-- spawns take the resistant variant of the dominant type. Variants are generated in the data stage
-- (startup setting bd-enable-adaptation).
return {
  types = { "physical", "explosion", "fire", "acid", "laser", "electric", "poison" },
  units = { "small-biter", "medium-biter", "big-biter", "behemoth-biter",
            "small-spitter", "medium-spitter", "big-spitter", "behemoth-spitter" },
  resist = 50,            -- percent resistance added to the variant's type
  -- tint of the variants' mask layers, per type
  tints = { physical = { 0.55, 0.55, 0.6 }, explosion = { 0.9, 0.45, 0.1 }, fire = { 0.95, 0.2, 0.1 },
            acid = { 0.45, 0.9, 0.2 }, laser = { 0.3, 0.5, 1 }, electric = { 0.7, 0.85, 1 }, poison = { 0.55, 0.3, 0.8 } },
  threshold = 20000,      -- damage of the dominant type before the hive adapts
  share = 0.4,            -- the dominant type's share of all damage
  decay = 0.97,           -- per minute
  period = 3600,
  mirror = { min_tier = 5, reward_mult = 1.25, xp_mult = 1.15, default = "physical" },
}
