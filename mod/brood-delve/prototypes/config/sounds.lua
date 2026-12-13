-- Event sounds (pure data): the mod's own sounds (prototypes/sounds.lua, "bd-*") plus vanilla utility
-- sounds where none was made. nil = silent. Every string here is checked by the selftest.
return {
  level_up = "bd-sfx-level-up",
  relic = { common = nil, uncommon = nil, rare = "bd-sfx-relic-rare", epic = "bd-sfx-relic-epic",
            legendary = "bd-sfx-relic-legendary", hive_touched = "bd-sfx-relic-legendary" },
  puzzle_solved = "bd-sfx-puzzle-solved",
  boss_intro = "bd-sfx-boss-intro",
  lair_awaken = "bd-sfx-lair-awaken",
  collapse_rumble = "bd-sfx-collapse-rumble",
  hall_record = "utility/new_objective",
  codex_tier = "utility/new_objective",
  incursion = "utility/alert_destroyed",
  -- dungeon ambience per theme: a seamless loop replayed every `ambient_period` ticks (file length 30.00 s)
  ambient = { fungal_warren = "bd-ambient-fungal-warren", acid_wastes = "bd-ambient-acid-wastes",
              chitin_depths = "bd-ambient-chitin-depths", crashed_hulk = "bd-ambient-crashed-hulk",
              ember_rift = "bd-ambient-ember-rift", flooded_burrows = "bd-ambient-flooded-burrows" },
  ambient_period = 1800,
}
