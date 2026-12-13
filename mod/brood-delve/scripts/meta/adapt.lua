-- Hive adaptation (pure): damage tally per type, decay, choice of the variant to spawn.
local A = {}

function A.add(tally, dtype, amount) tally[dtype] = (tally[dtype] or 0) + amount end

function A.decay(cfg, tally)
  for k, v in pairs(tally) do
    local n = v * cfg.decay
    tally[k] = n >= 1 and n or nil
  end
end

--- Dominant damage type the hive adapts to, or nil. mirror = max adaptation now (no threshold, default type).
function A.pick(cfg, tally, mirror)
  local total, best, best_v = 0, nil, 0
  for _, t in ipairs(cfg.types) do
    local v = tally[t] or 0
    total = total + v
    if v > best_v then best, best_v = t, v end
  end
  if mirror then return best or cfg.mirror.default end
  if best and best_v >= cfg.threshold and best_v >= cfg.share * total then return best end
  return nil
end

--- Variant prototype name of a unit for a type (nil when the unit has no variants).
function A.variant(cfg, unit, dtype)
  for _, u in ipairs(cfg.units) do
    if u == unit then return "bd-" .. unit .. "-adapt-" .. dtype end
  end
end

return A
