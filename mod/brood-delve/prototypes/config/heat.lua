-- Heat (M8, pure data): pressures chosen before a descent. Most force an existing lair affix (`affix`);
-- the others are read by their own systems (budget, elites, shrine, boss, satchel). heat = sum of costs.
return {
  loot_per_heat = 0.10,     -- reward x (1 + loot_per_heat * heat)
  xp_per_heat = 0.08,       -- xp x (1 + xp_per_heat * heat)
  ilvl_per_heat = 0.25,     -- relic item level + floor(heat * ilvl_per_heat)
  party_scale = 0.6,        -- threat budget x (1 + party_scale * (players - 1))
  party_radius = 12,        -- players this close to the entrance go down together
  pressures = {
    { id = "swarm", cost = 1, budget = 1.25 },
    { id = "elites", cost = 2, elite_mult = 2 },
    { id = "armored", cost = 1, affix = "armored" },
    { id = "darkness", cost = 1, affix = "darkness" },
    { id = "timer", cost = 2, affix = "collapsing" },
    { id = "no_shrine", cost = 1 },
    { id = "boss_enraged", cost = 2 },
    { id = "small_satchel", cost = 1, satchel_mult = 0.5 },
    { id = "no_construction", cost = 2, affix = "no_construction" },
    { id = "fragile", cost = 2, affix = "fragile" },
    { id = "toxic", cost = 1, affix = "toxic_air" },
    { id = "hunting", cost = 2, affix = "hunting" },
  },
}
