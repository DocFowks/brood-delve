-- RPG core balance (pure data, shared by control stage and tests).
return {
  xp = {
    x0 = 100, exp = 1.6,             -- xp_to_next(L) = floor(x0 * L ^ exp)
    k_kill = 1, kill_exp = 0.6,      -- kill xp = k_kill * max_health ^ kill_exp (* elite_mult)
    elite_mult = 3,
    k_room = 0.5,                    -- room cleared: k_room * room budget, to every member on the surface
    k_clear = 0.1,                   -- dungeon cleared: k_clear * tier * total budget
    k_research = 0.5,                -- bd-factory-xp: research units * level * k_research
    rocket = 2000,                   -- bd-factory-xp: rocket launched
    bonus_point_every = 10,          -- +1 talent point every N levels
  },
  low_health = 0.35,                 -- Adrenaline threshold (share of max health)
  condition_period = 30,             -- ticks between conditional stat checks
  abilities = {
    mask = { key = "bd-mask" },
    charm = { key = "bd-charm", range = 12, cooldown = 1200, follow_period = 60, follow_radius = 4, engage_radius = 12 },
    recall = { key = "bd-recall" },
  },
  thrall_force = "bd-thralls",
  drones = { name = "defender", period = 1800, count = 2, max = 5 }, -- max = Drone Swarm's following robot bonus
  teleport_invulnerable = 120,       -- Escape Artist, ticks after each dungeon teleport
  hud_period = 30,
}
