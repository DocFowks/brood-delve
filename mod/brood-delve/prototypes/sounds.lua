-- Sound prototypes for the mod's own audio files (sound/sfx, sound/ambient): runtime code plays them by name
-- through prototypes/config/sounds.lua. Loudness is baked into the files (calibrated on vanilla sounds).
local ROOT = "__brood-delve__/sound/"

local SFX = { "lair-awaken", "level-up", "relic-rare", "relic-epic", "relic-legendary", "puzzle-solved",
              "collapse-rumble", "boss-intro" }
local AMBIENT = { "fungal-warren", "acid-wastes", "chitin-depths", "crashed-hulk", "ember-rift", "flooded-burrows" }

local protos = {}
for _, n in ipairs(SFX) do
  protos[#protos + 1] = { type = "sound", name = "bd-sfx-" .. n, category = "game-effect",
                          filename = ROOT .. "sfx/" .. n .. ".ogg", volume = 1 }
end
for _, n in ipairs(AMBIENT) do
  protos[#protos + 1] = { type = "sound", name = "bd-ambient-" .. n, category = "ambient",
                          filename = ROOT .. "ambient/" .. n .. ".ogg", volume = 1 }
end
data:extend(protos)
