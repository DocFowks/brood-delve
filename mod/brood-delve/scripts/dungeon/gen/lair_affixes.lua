-- Lair affixes of a run (pure): how many, which (weighted, tier, incompatibilities), multipliers.
local Rng = require("scripts.core.rng")
local hash = require("scripts.core.hash")

local LA = {}

function LA.count(cfg, tier)
  local c = cfg.count
  return math.max(0, math.min(c.max, c.base + math.floor(tier / c.per_tiers)))
end

local function ids(cfg)
  local out = {}
  for id in pairs(cfg.affixes) do out[#out + 1] = id end
  table.sort(out)
  return out
end

local function compatible(cfg, id, set)
  local a = cfg.affixes[id]
  for other in pairs(set) do
    if (a.incompatible_with or {})[other] or (cfg.affixes[other].incompatible_with or {})[id] then return false end
  end
  return true
end

--- p = { seed, tier, positive (extra positive affixes, Deep Delver), force (list, debug) }.
--- Returns the list of affix ids, in draw order.
function LA.roll(cfg, p)
  if p.force then
    local out = {}
    for _, id in ipairs(p.force) do if cfg.affixes[id] then out[#out + 1] = id end end
    return out
  end
  local rng = Rng.new(hash.combine(p.seed, "lair-affixes"))
  local all = ids(cfg)
  local out, set = {}, {}
  local function draw(positive_only)
    local list = {}
    for _, id in ipairs(all) do
      local a = cfg.affixes[id]
      if not set[id] and p.tier >= a.min_tier and (not positive_only or a.positive) and compatible(cfg, id, set) then
        list[#list + 1] = { id = id, w = a.weight }
      end
    end
    if #list == 0 then return end
    local id = rng:weighted(list, "w").id
    out[#out + 1] = id
    set[id] = true
  end
  for _ = 1, LA.count(cfg, p.tier) do draw(false) end
  for _ = 1, p.positive or 0 do draw(true) end
  return out
end

function LA.set(list)
  local s = {}
  for _, id in ipairs(list or {}) do s[id] = true end
  return s
end

--- Product of the reward and xp multipliers.
function LA.mults(cfg, list)
  local r, x = 1, 1
  for _, id in ipairs(list or {}) do
    local a = cfg.affixes[id]
    r, x = r * (a.reward_mult or 1), x * (a.xp_mult or 1)
  end
  return r, x
end

return LA
