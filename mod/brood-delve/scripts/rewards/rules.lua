-- M7 reward rules (pure): drops, schematic pity, Insight cap, force bonuses, Extraction Link ids.
local Rng = require("scripts.core.rng")
local hash = require("scripts.core.hash")

local R = {}

--- Chitin dropped by one kill: 0 or a count. p = { seed, tier, harvest = rank }.
function R.chitin(cfg, p)
  local d = cfg.drops.chitin
  local rng = Rng.new(p.seed)
  local chance = math.min(1, d.chance * (1 + cfg.drops.harvest_per_rank * (p.harvest or 0)))
  if rng:float() >= chance then return 0 end
  return math.floor(rng:int(d.count[1], d.count[2]) * (1 + d.per_tier * (p.tier - 1)))
end

--- Samples dropped by an elite kill. p = { seed, harvest }.
function R.samples(cfg, p)
  local n = Rng.new(p.seed):float() < cfg.drops.sample.elite_chance and 1 or 0
  if (p.harvest or 0) >= 3 then n = n + cfg.drops.sample.harvest_rank3 end
  return n
end

--- Schematic roll at a major cache with a pity counter. Returns got (bool), new counter.
function R.schematic(cfg, seed, misses)
  local got = (misses + 1 >= cfg.schematic.pity) or Rng.new(seed):float() < cfg.schematic.chance
  return got, got and 0 or misses + 1
end

--- Insight: how many sparks may be turned into research now. window = { {tick, units} } (pruned in place),
--- cap = research units allowed per window. Returns the number of sparks to take.
function R.insight_take(cfg, window, tick, sparks, cap)
  local w = cfg.insight.window
  local used = 0
  for i = #window, 1, -1 do
    if tick - window[i].tick >= w then table.remove(window, i) else used = used + window[i].units end
  end
  local room = math.floor((cap - used) / cfg.insight.spark_units)
  local take = math.max(0, math.min(sparks, room))
  if take > 0 then window[#window + 1] = { tick = tick, units = take * cfg.insight.spark_units } end
  return take
end

--- Adds a capped bonus step. state = { [key] = total }. Returns the delta actually added.
function R.bonus(state, b)
  local cur = state[b.key] or 0
  local delta = math.max(0, math.min(b.step, b.cap - cur))
  state[b.key] = cur + delta
  return delta
end

--- Extraction Link id of a lair: stable, non-zero, fits in uint32.
function R.link_id(lair_id) return (hash.combine(0x5ea1, "link", lair_id) % 0x7fffffff) + 1 end

--- Is this ore vein a hive-ore vein? (deterministic per room)
function R.hive_ore(cfg, seed, room_id, tier)
  if tier < cfg.hive_ore.min_tier then return false end
  return Rng.new(hash.combine(seed, "hive_ore", room_id)):float() < cfg.hive_ore.share
end

--- Evolution drop of a purge, respecting the hourly cap. log = { {tick, amount} } (pruned in place).
function R.purge_evo(cfg, log, tick, tier)
  local used = 0
  for i = #log, 1, -1 do
    if tick - log[i].tick >= cfg.purge.evo_window then table.remove(log, i) else used = used + log[i].amount end
  end
  local amount = math.max(0, math.min(cfg.purge.evo_per_tier * tier, cfg.purge.evo_cap_per_hour - used))
  if amount > 0 then log[#log + 1] = { tick = tick, amount = amount } end
  return amount
end

return R
