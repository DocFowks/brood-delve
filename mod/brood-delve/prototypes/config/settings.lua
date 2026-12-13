-- Single source of truth for every mod setting (read by settings.lua; values read at runtime
-- through `settings.*["<name>"].value`). Order strings drive the in-game settings list.
local S = {}

local function int(name, stage, default, min, max, order)
  S[#S + 1] = { type = "int-setting", name = name, setting_type = stage, default_value = default,
                minimum_value = min, maximum_value = max, order = order }
end
local function double(name, stage, default, min, max, order)
  S[#S + 1] = { type = "double-setting", name = name, setting_type = stage, default_value = default,
                minimum_value = min, maximum_value = max, order = order }
end
local function bool(name, stage, default, order)
  S[#S + 1] = { type = "bool-setting", name = name, setting_type = stage, default_value = default, order = order }
end
local function choice(name, stage, default, allowed, order)
  S[#S + 1] = { type = "string-setting", name = name, setting_type = stage, default_value = default,
                allowed_values = allowed, order = order }
end

-- startup (prototype generation)
int("bd-max-tier", "startup", 10, 3, 20, "a-a")
bool("bd-enable-adaptation", "startup", true, "a-b")
double("bd-boss-scale", "startup", 2.0, 1.0, 3.0, "a-d")

-- runtime-global: world & lairs
int("bd-lair-region-size", "runtime-global", 8, 3, 32, "b-a")
double("bd-lair-density", "runtime-global", 0.55, 0.0, 1.0, "b-b")
int("bd-lair-min-spawn-distance", "runtime-global", 300, 0, 5000, "b-c")
int("bd-tier-step-tiles", "runtime-global", 400, 50, 5000, "b-d")
bool("bd-enable-incursions", "runtime-global", true, "b-e")
int("bd-incursion-interval-minutes", "runtime-global", 25, 1, 600, "b-f")
int("bd-outpost-starve-minutes", "runtime-global", 30, 1, 600, "b-g")

-- runtime-global: instances & performance
int("bd-max-instances", "runtime-global", 4, 1, 32, "c-a")
int("bd-instance-ttl-minutes", "runtime-global", 20, 1, 600, "c-b")
int("bd-gen-chunks-per-tick", "runtime-global", 1, 1, 64, "c-c") -- slots per tick: half a chunk of tiles, or one chunk of decoratives
int("bd-gen-entities-per-tick", "runtime-global", 60, 5, 1000, "c-d")

-- runtime-global: progression & rewards
double("bd-xp-multiplier", "runtime-global", 1.0, 0.1, 10.0, "d-a")
double("bd-loot-multiplier", "runtime-global", 1.0, 0.1, 10.0, "d-b")
bool("bd-factory-xp", "runtime-global", false, "d-c")
int("bd-level-cap", "runtime-global", 60, 10, 200, "d-d")
double("bd-research-insight-cap", "runtime-global", 0.5, 0.0, 10.0, "d-e")
choice("bd-death-penalty", "runtime-global", "echo_cache", { "echo_cache", "lose_half", "hardcore_reset" }, "d-f")

-- startup: relics (M5). Above 4, the extra relic slots take any base.
int("bd-relic-base-slots", "startup", 4, 4, 8, "f-a")

-- runtime-global: diagnostics
bool("bd-debug-logging", "runtime-global", false, "z-a")

-- runtime-per-user
bool("bd-show-hud", "runtime-per-user", true, "e-a")
bool("bd-damage-numbers", "runtime-per-user", true, "e-b")
bool("bd-confirm-heat", "runtime-per-user", true, "e-c")

return S
