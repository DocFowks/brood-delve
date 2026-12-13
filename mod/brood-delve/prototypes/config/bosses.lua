-- Bosses (M6b, pure data). One boss per dungeon, picked from the theme and the run seed, with its
-- signature and two mechanics drawn from the pool. Health: the prototype's own health, times hp_mult(tier)
-- applied by script (damage partly healed back) so one prototype serves every tier.
return {
  hp = { base = 1, per_tier = 0.35 },       -- effective health multiplier = base + per_tier * (tier - 1)
  xp_mult = 5,                              -- boss kill xp = elite xp x this
  bar = { width = 360, name = "bd_boss_bar" },
  epithets = 8,                             -- generated name: "<boss>, <epithet N>" (locale bd-boss-epithet.N)
  satellite_radius = 5, spread = 6,         -- satellites around the boss, sacs / turrets around the center
  bosses = {
    broodmother = { base = "biter-spawner", scale = 2, max_health = 6000, themes = { fungal_warren = 1, chitin_depths = 1, flooded_burrows = 1 },
                    icon = "broodmother", tint = { 0.85, 0.55, 0.95 }, art = "broodmother",
                    signature = { sacs = 4, sac_entity = "bd-egg-sac", sac_period = 600, sac_units = 3 } },
    behemoth_alpha = { base = "behemoth-biter", scale = 2, max_health = 9000, themes = { chitin_depths = 1, ember_rift = 1 },
                       icon = "behemoth-alpha", tint = { 1, 0.45, 0.3 }, skin = { name = "molten-carapace", family = "biter" },
                       signature = { charge_period = 480, charge_sticker = "bd-boss-charge-sticker", enrage_below = 0.3 } },
    acid_queen = { base = "behemoth-spitter", scale = 2, max_health = 7000, themes = { acid_wastes = 1, fungal_warren = 1 },
                   icon = "acid-queen", tint = { 0.6, 1, 0.3 }, skin = { name = "acid-crust", family = "spitter" },
                   signature = { pool_period = 300, pool = "acid-splash-fire-spitter-behemoth", pools = 3,
                                 retreat_at = 0.5, retreat_ticks = 900, retreat_adds = 6 } },
    worm_tyrant = { base = "behemoth-worm-turret", scale = 2.2, max_health = 8000, themes = { acid_wastes = 1, ember_rift = 1 },
                    icon = "worm-tyrant", tint = { 1, 0.75, 0.35 },
                    signature = { satellites = 4, satellite = "big-worm-turret", burrow_at = { 0.66, 0.33 } } },
    corrupted_core = { base = "gun-turret", scale = 2, max_health = 7000, themes = { crashed_hulk = 1 },
                       icon = "corrupted-core", tint = { 1, 0.3, 0.3 }, ammo = "piercing-rounds-magazine", art = "corrupted-core",
                       signature = { pylons = 4, pylon_entity = "bd-boss-pylon", turrets = 3, turret = "gun-turret" } },
  },
  mechanics = {
    adds_waves = { weight = 3, period = 900, units = { base = 4, per_tier = 0.5 } },
    shield_phase = { weight = 2, at = 0.5, pylons = 3, incompatible_with = { corrupted_core = true } },
    arena_hazard = { weight = 2, period = 420, count = 4, fire = "fire-flame", acid = "acid-splash-fire-spitter-big" },
    summon_elites = { weight = 2, at = { 0.75, 0.4 }, count = 2 },
    enrage_timer = { weight = 1, ticks = 3 * 3600, incompatible_with = { behemoth_alpha = true } },
  },
  pylon = { entity = "bd-boss-pylon", radius = 9 },
  -- 1.1.0 graphics (graphics/entity/<name>/<name>{,-shadow,-glow}.png + sidecars, scale 0.5): `art` on a boss
  -- replaces the spawner body / turret base (no boss scaling); `skin` = { name, family }: graphics/entity/skins/<name>/
  -- <family>-{run,attack,die}-skin, one more layer after the masks of the run, attack and dying animations (the boss
  -- gets a corpse of its own). Sacs and pylons below.
  art = { sac = "egg-sac", pylon = "boss-pylon" },
  -- broodlings: the biters hatched from the Broodmother's egg sacs wear their own skin ("bd-<unit>-brood")
  broodling = { suffix = "-brood", skin = { name = "hive-veins", family = "biter" },
                units = { "small-biter", "medium-biter", "big-biter", "behemoth-biter" } },
  enrage = { sticker = "bd-boss-enrage-sticker", damage_mult = 1.5 },
}
