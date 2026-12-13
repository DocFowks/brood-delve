-- Shrine boons (M6c, pure data). A shrine offers each player a few boons (seeded: run, room, player); the
-- chosen one lasts until the player leaves the dungeon or dies. Effects use the talent format
-- (mod / dmg / val / flag) and go through Stats.total like relics. tree = Discipline it plays with: the
-- offer favors the trees the player invested in (synergy). icon = any sprite path (vanilla items).
return {
  offer = 3,                 -- boons shown at a shrine
  deep_delver_bonus = 1,     -- more with the Deep Delver keystone
  synergy = 1.5,             -- weight x this for a boon of a tree with talent points
  rarity = {
    common = { weight = 60, color = { 0.85, 0.85, 0.85 } },
    rare = { weight = 30, color = { 0.35, 0.65, 1 } },
    epic = { weight = 10, color = { 0.8, 0.45, 1 } },
  },
  turret_acid = { share = 0.25, damage = "acid" }, -- flag turret_acid: turrets add this share as acid damage
  shrine = { entity = "bd-shrine", radius = 6 },   -- the shrine; players entering its room get the offer
  boons = {
    -- common
    { id = "swift", rarity = "common", tree = "pathfinder", icon = "item/exoskeleton-equipment",
      effects = { { type = "mod", mod = "character_running_speed_modifier", v = 0.15 } } },
    { id = "hardy", rarity = "common", tree = "vanguard", icon = "item/energy-shield-equipment",
      effects = { { type = "mod", mod = "character_health_bonus", v = 100 } } },
    { id = "keen_edge", rarity = "common", tree = "vanguard", icon = "item/piercing-rounds-magazine",
      effects = { { type = "dmg", key = "all", v = 0.10 } } },
    { id = "scavenger", rarity = "common", tree = "artificer", icon = "item/iron-chest",
      effects = { { type = "val", key = "loot_mult", v = 0.15 } } },
    { id = "leech", rarity = "common", tree = "vanguard", icon = "item/raw-fish",
      effects = { { type = "val", key = "kill_heal", v = 0.02 } } },
    { id = "thick_chitin", rarity = "common", tree = "vanguard", icon = "item/heavy-armor",
      effects = { { type = "val", key = "damage_reduction", v = 0.08 } } },
    { id = "long_arms", rarity = "common", tree = "artificer", icon = "item/fast-inserter",
      effects = { { type = "mod", mod = "character_reach_distance_bonus", v = 4 },
                  { type = "mod", mod = "character_build_distance_bonus", v = 4 } } },
    { id = "pack_mule", rarity = "common", tree = "pathfinder", icon = "item/wooden-chest",
      effects = { { type = "val", key = "satchel_slots", v = 4 } } },
    { id = "elite_hunter", rarity = "common", tree = "xenologist", icon = "item/radar",
      effects = { { type = "dmg", key = "elite", v = 0.20 } } },
    { id = "demolisher", rarity = "common", tree = "artificer", icon = "item/grenade",
      effects = { { type = "dmg", key = "explosion", v = 0.20 } } },
    { id = "turret_tuning", rarity = "common", tree = "artificer", icon = "item/gun-turret",
      effects = { { type = "dmg", key = "turret", v = 0.15 } } },
    { id = "quick_hands", rarity = "common", tree = "artificer", icon = "item/assembling-machine-1",
      effects = { { type = "mod", mod = "character_crafting_speed_modifier", v = 0.5 } } },
    -- rare
    { id = "acid_rounds", rarity = "rare", tree = "artificer", icon = "item/poison-capsule",
      effects = { { type = "flag", key = "turret_acid" }, { type = "dmg", key = "turret", v = 0.10 } } },
    { id = "hive_battery", rarity = "rare", tree = "xenologist", icon = "item/battery",
      effects = { { type = "val", key = "socket_kill", v = 0.02 } } },
    { id = "extra_companion", rarity = "rare", tree = "xenologist", icon = "item/distractor-capsule",
      effects = { { type = "val", key = "companions", v = 1 } } },
    { id = "free_recall", rarity = "rare", tree = "pathfinder", icon = "item/car",
      effects = { { type = "flag", key = "recall_free" } } },
    { id = "blood_frenzy", rarity = "rare", tree = "vanguard", icon = "item/submachine-gun",
      effects = { { type = "val", key = "kill_heal", v = 0.04 }, { type = "dmg", key = "all", v = 0.05 } } },
    { id = "bulwark", rarity = "rare", tree = "vanguard", icon = "item/stone-wall",
      effects = { { type = "val", key = "damage_reduction", v = 0.15 },
                  { type = "mod", mod = "character_running_speed_modifier", v = -0.05 } } },
    { id = "lucky", rarity = "rare", tree = "pathfinder", icon = "item/steel-chest",
      effects = { { type = "val", key = "loot_mult", v = 0.30 } } },
    { id = "wise", rarity = "rare", tree = "xenologist", icon = "item/lab",
      effects = { { type = "val", key = "xp_mult", v = 0.25 } } },
    { id = "masked_hunter", rarity = "rare", tree = "xenologist", icon = "item/cliff-explosives",
      effects = { { type = "val", key = "mask_ticks", v = 600 } } },
    -- epic
    { id = "glass_fury", rarity = "epic", tree = "vanguard", icon = "item/rocket-launcher",
      effects = { { type = "dmg", key = "all", v = 0.35 }, { type = "val", key = "damage_taken", v = 0.20 } } },
    { id = "titan", rarity = "epic", tree = "vanguard", icon = "item/power-armor-mk2",
      effects = { { type = "mod", mod = "character_health_bonus", v = 300 }, { type = "dmg", key = "all", v = 0.10 } } },
    { id = "apex_pack", rarity = "epic", tree = "xenologist", icon = "item/defender-capsule",
      effects = { { type = "val", key = "companions", v = 2 }, { type = "dmg", key = "companion", v = 0.30 } } },
    { id = "treasure_sense", rarity = "epic", tree = "pathfinder", icon = "item/radar",
      effects = { { type = "val", key = "loot_mult", v = 0.50 }, { type = "flag", key = "reveal" } } },
  },
}
