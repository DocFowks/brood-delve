-- Entry point. Run through tools/run_tests.py (real Lua 5.2 via lupa).
-- Optional global TEST_FILTER (substring) limits the suites that run.
local T = require("lib.t")

local SUITES = {
  "test_hash", "test_rng", "test_events", "test_storage", "test_commands",
  "test_placement_math", "test_lifecycle_rules", "test_scheduler", "test_dungeon_gen",
  "test_population", "test_loot", "test_death",
  "test_xp", "test_talents", "test_stats", "test_damage_rules", "test_abilities",
  "test_relics", "test_relic_effects", "test_relic_forge", "test_relic_describe",
  "test_archetypes", "test_lair_affixes", "test_puzzles", "test_bosses", "test_boons", "test_rewards", "test_meta",
  "test_weapon_rules",
}

for _, name in ipairs(SUITES) do
  if not TEST_FILTER or name:find(TEST_FILTER, 1, true) then
    local ok, err = pcall(require, name)
    if not ok then
      T.failed = T.failed + 1
      T.failures[#T.failures + 1] = name .. " (load): " .. tostring(err)
    end
  end
end

return T.passed, T.failed, table.concat(T.failures, "\n")
