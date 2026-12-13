-- Heat (pure): pressures -> heat, forced affixes, reward multipliers, other effects.
local H = {}

local function by_id(cfg)
  local out = {}
  for _, p in ipairs(cfg.pressures) do out[p.id] = p end
  return out
end

--- Known pressure ids of a list (unknown ones dropped, order kept, no duplicates).
function H.clean(cfg, list)
  local idx, seen, out = by_id(cfg), {}, {}
  for _, id in ipairs(list or {}) do
    if idx[id] and not seen[id] then seen[id] = true; out[#out + 1] = id end
  end
  return out
end

function H.total(cfg, list)
  local idx, n = by_id(cfg), 0
  for _, id in ipairs(H.clean(cfg, list)) do n = n + idx[id].cost end
  return n
end

--- Lair affixes after the pressures: forced affixes are added; rolled affixes incompatible with them are dropped.
--- lcfg = lair affixes config.
function H.affixes(cfg, lcfg, rolled, list)
  local idx = by_id(cfg)
  local forced, fset = {}, {}
  for _, id in ipairs(H.clean(cfg, list)) do
    local a = idx[id].affix
    if a and lcfg.affixes[a] and not fset[a] then fset[a] = true; forced[#forced + 1] = a end
  end
  local function clash(x, y)
    return ((lcfg.affixes[x].incompatible_with or {})[y]) or ((lcfg.affixes[y].incompatible_with or {})[x])
  end
  local out = {}
  for _, id in ipairs(rolled or {}) do
    local keep = not fset[id]
    for f in pairs(fset) do if keep and clash(id, f) then keep = false end end
    if keep then out[#out + 1] = id end
  end
  for _, a in ipairs(forced) do out[#out + 1] = a end
  return out
end

--- Reward, xp multipliers and relic item-level bonus of a heat.
function H.mults(cfg, heat)
  return 1 + cfg.loot_per_heat * heat, 1 + cfg.xp_per_heat * heat, math.floor(heat * cfg.ilvl_per_heat)
end

--- A pressure's field (budget, elite_mult, satchel_mult) or the default when the pressure is off.
function H.value(cfg, list, id, field, default)
  for _, x in ipairs(H.clean(cfg, list)) do
    if x == id then return by_id(cfg)[id][field] or default end
  end
  return default
end

function H.has(cfg, list, id)
  for _, x in ipairs(H.clean(cfg, list)) do if x == id then return true end end
  return false
end

return H
