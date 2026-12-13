-- Relic drops from Brood Caches and elites: rolled from the run seed (no save-scum), into the satchel.
local cfg = require("prototypes.config.relics")
local hash = require("scripts.core.hash")
local Relic = require("scripts.relics.gen")
local Items = require("scripts.relics.items")
local Satchel = require("scripts.dungeon.satchel")
local Sound = require("scripts.core.sound")

local Drops = {}

--- Gives relic `r` to the player's satchel and announces it.
function Drops.give(player, r)
  Items.with_new(r, function(stack) Satchel.put_stack(player, stack) end)
  storage.relic_drops[player.index] = (storage.relic_drops[player.index] or 0) + 1
  Sound.player(player, "relic", r.rarity)
  local c = Relic.rarity(cfg, r.rarity).color
  player.print({ "bd.relic-found", string.format("[color=%.2f,%.2f,%.2f]%s[/color]", c[1], c[2], c[3], r.name),
                 { "bd-rarity." .. r.rarity }, { "bd-relic-base." .. r.base } })
end

--- Cache roll (seed = Loot.seed of the cache and player). mult = loot multipliers. Returns the relic or nil.
function Drops.cache(player, inst, seed, major, mult)
  local chance = (major and cfg.drops.major_cache or cfg.drops.generic_cache) * mult
  local r = Relic.drop(cfg, { seed = seed, tier = inst.tier + (inst.ilvl_bonus or 0), chance = chance })
  if r then Drops.give(player, r) end
  return r
end

--- Elite killed by `player` (rec.key = "<room>:<spawn index>" from the plan).
function Drops.elite(player, inst, key, mult)
  local r = Relic.drop(cfg, { seed = hash.combine(inst.run_seed, "elite", key, player.index), tier = inst.tier + (inst.ilvl_bonus or 0),
                              chance = cfg.drops.elite * mult })
  if r then Drops.give(player, r) end
  return r
end

return Drops
