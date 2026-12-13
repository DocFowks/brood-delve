-- Shrine boons (pure): seeded offers weighted by rarity and Discipline synergy, effects of chosen boons.
local Rng = require("scripts.core.rng")
local hash = require("scripts.core.hash")

local B = {}

function B.get(cfg, id)
  for _, b in ipairs(cfg.boons) do if b.id == id then return b end end
end

--- Number of boons offered (Deep Delver adds some).
function B.count(cfg, deep_delver) return cfg.offer + (deep_delver and cfg.deep_delver_bonus or 0) end

--- Offer for one player at one shrine: p = { seed, room, player, n, trees = { [tree] = points } }.
--- Distinct boons, deterministic for the same inputs.
function B.offer(cfg, p)
  local rng = Rng.new(hash.combine(p.seed, "shrine", p.room, p.player))
  local pool = {}
  for _, b in ipairs(cfg.boons) do
    local w = cfg.rarity[b.rarity].weight
    if p.trees and (p.trees[b.tree] or 0) > 0 then w = w * cfg.synergy end
    pool[#pool + 1] = { id = b.id, w = w }
  end
  local out = {}
  for _ = 1, math.min(p.n, #pool) do
    local pick = rng:weighted(pool, "w")
    out[#out + 1] = pick.id
    for i, e in ipairs(pool) do if e == pick then table.remove(pool, i); break end end
  end
  return out
end

--- Effects of a list of boon ids (talent format, for Stats.total's extra list).
function B.effects(cfg, ids)
  local out = {}
  for _, id in ipairs(ids or {}) do
    local b = B.get(cfg, id)
    for _, e in ipairs(b and b.effects or {}) do out[#out + 1] = e end
  end
  return out
end

return B
