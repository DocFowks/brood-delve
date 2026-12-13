-- Signature weapons W1 (pure data, shared by data stage, control stage and tests).
-- Spec: docs/specs/2026-12-13-W1-weapons-spec.md. Every game value of the four weapons lives here.
-- Damage of the mechanics is applied by script: base * (1 + force ammo damage modifier of the weapon's category).
return {
  subgroup = "bd-weapons",
  categories = { chimera = "bd-chimera", arc = "bd-arc", shard = "bd-shard", glaive = "bd-glaive" },

  -- data-updates.lua: each existing vanilla tech "<prefix><n>" gets ammo-damage for `cats` (same modifier as its
  -- `like` category effect) and, with gun_speed, gun-speed (same modifier as its `like` gun-speed effect).
  tech_scaling = {
    { prefix = "physical-projectile-damage-", like = "bullet", cats = { "bd-chimera", "bd-shard", "bd-glaive" } },
    { prefix = "weapon-shooting-speed-", like = "bullet", cats = { "bd-chimera", "bd-shard", "bd-glaive" }, gun_speed = true },
    { prefix = "laser-weapons-damage-", like = "laser", cats = { "bd-arc" } },
  },
  max_tech_level = 7,

  -- A. Chimera rifle: hits with the damage type the target resists least.
  chimera = {
    gun = "bd-chimera-rifle", ammo = "bd-chimera-rounds", effect = "bd-chimera",
    cooldown = 6, range = 20, magazine = 10,
    base = 5,
    streak = 3,                -- same type this many times in a row on one target ...
    block_ticks = 300,         -- ... and the target "adapts": that type is blocked for it this long
    flash_ticks = 10,
    state_ttl = 600,           -- per-target state dropped after this many ticks without a hit
  },

  -- B. Arc caster: lightning that jumps from enemy to enemy, one more jump on a wet target.
  arc = {
    gun = "bd-arc-caster", ammo = "bd-arc-cell", effect = "bd-arc",
    cooldown = 45, range = 18, magazine = 5,
    damage_type = "electric",
    first = 60, jumps = 4, jump_range = 6, falloff = 0.85, jump_delay = 4,
    wet_mult = 1.5, wet_extra_jumps = 1,
    beam = "bd-arc-beam", beam_ticks = 8, beam_tint = { 0.45, 1, 0.85 },
    wet_tiles = { "water-shallow", "water-mud", "water", "water-green", "deepwater", "deepwater-green" },
    acid_fire_pattern = "^acid%-splash%-fire%-", acid_radius = 1.5,
  },

  -- D. Shard gun: shards pile up on the target, five of them shatter.
  shard = {
    gun = "bd-shard-gun", ammo = "bd-shard-magazine", effect = "bd-shard",
    cooldown = 6, range = 18, magazine = 20,
    bullet = 3,                -- physical, data side
    max = 5, ttl = 240,
    per_stack = 5, damage_type = "laser",
    spread = { radius = 3.5, targets = 4 },
    death = { min = 2, per_stack = 4, radius = 2.5 },
    max_shatters_per_tick = 8,
  },

  -- G. Chitin glaive: pierces out to max range, flies back, refunded when caught.
  glaive = {
    gun = "bd-glaive-launcher", ammo = "bd-chitin-glaive",
    throw_effect = "bd-glaive-throw", turn_effect = "bd-glaive-turn", catch_effect = "bd-glaive-catch",
    out_projectile = "bd-glaive-out", back_projectile = "bd-glaive-back",
    cooldown = 60, range = 22, magazine = 1,
    out_damage = 48, back_damage = 32,
    out_speed = 0.6, back_speed = 0.45,
    -- the way back is a straight line to where the shooter stood at the turn (a homing projectile only hits its
    -- target, which would be the shooter); caught if the shooter is within catch_radius of where it lands
    catch_radius = 2, back_overshoot = 1,
    -- a projectile only passes through what it kills: the projectiles are visual only (no collision) and the
    -- script hits every foe within hit_radius of the glaive's computed position, once per flight
    hit_radius = 1.0,
    ttl = 600,                       -- a glaive record older than this is dropped (projectile lost)
    tint = { 0.85, 0.7, 0.45, 1 },   -- fallback sprite (vanilla grenade) tint
  },

  -- Recipes (all disabled until their tech). count = result count.
  recipes = {
    { name = "bd-chimera-rifle", time = 10, ingredients = { { "submachine-gun", 1 }, { "bd-chitin-plate", 10 }, { "bd-xeno-data", 5 }, { "bd-schematic", 1 } } },
    { name = "bd-chimera-rounds", count = 5, time = 6, ingredients = { { "piercing-rounds-magazine", 5 }, { "bd-xeno-data", 1 } } },
    { name = "bd-shard-gun", time = 10, ingredients = { { "submachine-gun", 1 }, { "bd-chitin-plate", 15 }, { "bd-schematic", 1 } } },
    { name = "bd-shard-magazine", time = 2, ingredients = { { "firearm-magazine", 1 }, { "bd-chitin-plate", 2 } }, portable = true },
    { name = "bd-glaive-launcher", time = 10, ingredients = { { "bd-chitin-plate", 20 }, { "engine-unit", 2 }, { "bd-schematic", 1 } } },
    { name = "bd-chitin-glaive", count = 2, time = 3, ingredients = { { "bd-chitin-plate", 3 }, { "steel-plate", 1 } }, portable = true },
    { name = "bd-arc-caster", time = 15, ingredients = { { "bd-chitin-plate", 10 }, { "battery", 10 }, { "advanced-circuit", 5 }, { "bd-ichor-cell", 2 }, { "bd-schematic", 1 } } },
    { name = "bd-arc-cell", count = 2, time = 4, ingredients = { { "bd-ichor-cell", 1 }, { "battery", 1 }, { "copper-cable", 5 } } },
  },
  techs = {
    { name = "bd-hive-armory", icon = "hive-armory", fallback_icon = "military-3", prerequisites = { "bd-acid-weaponry" },
      count = 200, packs = { "a", "l", "m" },
      recipes = { "bd-chimera-rifle", "bd-chimera-rounds", "bd-shard-gun", "bd-shard-magazine", "bd-glaive-launcher", "bd-chitin-glaive" } },
    { name = "bd-arc-weaponry", icon = "arc-weaponry", fallback_icon = "laser-turret", prerequisites = { "bd-hive-armory", "battery" },
      count = 300, packs = { "a", "l", "m", "c" },
      recipes = { "bd-arc-caster", "bd-arc-cell" } },
  },

  -- Brood Cache entries (merged into the cache table like config/materials.lua `loot`).
  loot = {
    { item = "bd-shard-magazine", count = { 10, 20 }, weight = 1, min_tier = 2, max_tier = 20 },
    { item = "bd-chitin-glaive", count = { 3, 6 }, weight = 1, min_tier = 2, max_tier = 20 },
    { item = "bd-chimera-rounds", count = { 10, 20 }, weight = 0.8, min_tier = 4, max_tier = 20 },
    { item = "bd-arc-cell", count = { 3, 6 }, weight = 0.6, min_tier = 5, max_tier = 20 },
    { item = "bd-arc-cell", count = { 3, 6 }, weight = 0.6, min_tier = 5, max_tier = 20, themes = { flooded_burrows = true } },
  },

  -- Assets delivered by the Nano Banana / synth_sounds pipeline. A prototype pointing at a missing file breaks the
  -- load, so each one is used only once listed here; otherwise the vanilla fallback below. Update when files land
  -- (validate_assets.py lists them).
  delivered = {
    icons = {             -- item name -> true: graphics/icons/<name without bd->.png
      ["bd-chimera-rifle"] = true, ["bd-chimera-rounds"] = true, ["bd-arc-caster"] = true, ["bd-arc-cell"] = true,
      ["bd-shard-gun"] = true, ["bd-shard-magazine"] = true, ["bd-glaive-launcher"] = true, ["bd-chitin-glaive"] = true,
    },
    tech = { ["bd-hive-armory"] = true, ["bd-arc-weaponry"] = true }, -- graphics/technology/<icon>.png
    sounds = { ["chimera-shot"] = true, ["arc-zap"] = true, ["arc-jump"] = true, ["shard-shot"] = true,
               ["shard-shatter"] = true, ["glaive-throw"] = true, ["glaive-catch"] = true },
    glaive_sprite = true,  -- graphics/entity/glaive/glaive.png + sidecar
    shard_stack = true,    -- graphics/gui/shard-stack.png
  },
  -- Fallback icons: a vanilla icon tinted.
  fallback_icons = {
    ["bd-chimera-rifle"] = { gun = "submachine-gun", tint = { 0.85, 0.6, 1, 1 } },
    ["bd-chimera-rounds"] = { ammo = "piercing-rounds-magazine", tint = { 0.85, 0.6, 1, 1 } },
    ["bd-arc-caster"] = { gun = "flamethrower", tint = { 0.45, 1, 0.9, 1 } },
    ["bd-arc-cell"] = { item = "battery", tint = { 0.45, 1, 0.9, 1 } },
    ["bd-shard-gun"] = { gun = "submachine-gun", tint = { 0.75, 0.75, 1, 1 } },
    ["bd-shard-magazine"] = { ammo = "firearm-magazine", tint = { 0.75, 0.75, 1, 1 } },
    ["bd-glaive-launcher"] = { gun = "rocket-launcher", tint = { 0.85, 0.7, 0.45, 1 } },
    ["bd-chitin-glaive"] = { capsule = "grenade", tint = { 0.85, 0.7, 0.45, 1 } },
  },
  -- Sounds: sound/sfx/weapon-<id>.ogg when delivered. Gun sounds fall back to a vanilla file; event sounds are
  -- played by name (prototype "bd-sfx-weapon-<id>") and fall back to a utility sound path (nil = silent).
  gun_sounds = {
    chimera = { id = "chimera-shot", fallback = "__base__/sound/fight/submachine-gunshot-1.ogg" },
    arc = { id = "arc-zap", fallback = "__base__/sound/fight/electric-beam.ogg" },
    shard = { id = "shard-shot", fallback = "__base__/sound/fight/submachine-gunshot-2.ogg" },
    glaive = { id = "glaive-throw", fallback = "__base__/sound/fight/throw-projectile-1.ogg" },
  },
  event_sounds = {
    arc_jump = { id = "arc-jump", fallback = nil },
    shard_shatter = { id = "shard-shatter", fallback = "utility/new_objective" },
    glaive_catch = { id = "glaive-catch", fallback = "utility/inventory_move" },
  },
}
