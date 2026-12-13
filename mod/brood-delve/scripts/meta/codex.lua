-- Codex (pure): species of an entity name, kill tiers, damage bonus; Hall of Delves records.
local C = {}

--- Base species of a prototype name: elite and adaptation variants count as their base.
function C.species(cfg, name)
  name = name:match(cfg.elite_pattern) or name
  return name:match(cfg.adapt_pattern) or name
end

function C.tier(cfg, kills)
  local t = 0
  for i, need in ipairs(cfg.tiers) do if (kills or 0) >= need then t = i end end
  return t
end

function C.bonus(cfg, kills) return C.tier(cfg, kills) * cfg.dmg_per_tier end

--- Records a cleared delve in the Hall: keeps the best heat per lair. Returns true when it is a new record.
function C.record(hall, lair_id, heat, tick, names)
  local r = hall[lair_id]
  if r and r.heat >= heat then return false end
  hall[lair_id] = { heat = heat, tick = tick, names = names }
  return true
end

--- The best records: list of { lair, heat, tick, names }, highest heat first (then oldest), at most n.
function C.top(hall, n)
  local out = {}
  for id, r in pairs(hall) do out[#out + 1] = { lair = id, heat = r.heat, tick = r.tick, names = r.names } end
  table.sort(out, function(a, b)
    if a.heat ~= b.heat then return a.heat > b.heat end
    if a.tick ~= b.tick then return a.tick < b.tick end
    return a.lair < b.lair
  end)
  for i = #out, n + 1, -1 do out[i] = nil end
  return out
end

--- Threat budget factor of a party of n players.
function C.party(scale, n) return 1 + scale * math.max(0, (n or 1) - 1) end

return C
