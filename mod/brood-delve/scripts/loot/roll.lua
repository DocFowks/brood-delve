-- Brood Cache loot rolls (pure). Deterministic per (run seed, cache id, player index).
local Rng = require("scripts.core.rng")
local hash = require("scripts.core.hash")

local Loot = {}

function Loot.seed(run_seed, cache_id, player_index) return hash.combine(run_seed, "loot", cache_id, player_index) end

--- p = { tier, theme, seed, major?, mult? }. Returns { {name, count} } sorted by name, one entry per item.
function Loot.roll(lcfg, p)
  local rng = Rng.new(p.seed)
  local eligible = {}
  for _, e in ipairs(lcfg.entries) do
    if p.tier >= e.min_tier and p.tier <= e.max_tier and (not e.themes or e.themes[p.theme]) then
      eligible[#eligible + 1] = e
    end
  end
  if #eligible == 0 then return {} end
  local rolls = lcfg.rolls * (p.major and lcfg.major_rolls or 1)
  local scale = (1 + p.tier * lcfg.count_per_tier) * (p.mult or 1)
  local by = {}
  for _ = 1, rolls do
    local e = rng:weighted(eligible, "weight")
    local n = math.max(1, math.floor(rng:int(e.count[1], e.count[2]) * scale))
    by[e.item] = (by[e.item] or 0) + n
  end
  local out = {}
  for name, count in pairs(by) do out[#out + 1] = { name = name, count = count } end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

return Loot
