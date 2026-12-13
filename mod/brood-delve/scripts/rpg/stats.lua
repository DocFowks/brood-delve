-- Player stats (pure): totals from talents (relics join in M5) and drift-free application of the
-- character_* modifiers: value = current - applied + target, so other mods keep their share.
local Stats = {}

Stats.MODIFIERS = {
  "character_health_bonus", "character_running_speed_modifier", "character_crafting_speed_modifier",
  "character_build_distance_bonus", "character_reach_distance_bonus", "character_inventory_slots_bonus",
  "character_item_pickup_distance_bonus", "character_loot_pickup_distance_bonus",
  "character_maximum_following_robot_count_bonus",
}

local function value(e, rank)
  if type(e.v) == "table" then return e.v[math.min(rank, #e.v)] end
  return e.v * rank
end

local function add(out, e, v)
  if e.type == "mod" then out.mods[e.mod] = (out.mods[e.mod] or 0) + v
  elseif e.type == "dmg" then out.dmg[e.key] = (out.dmg[e.key] or 0) + v
  elseif e.type == "val" then out.val[e.key] = (out.val[e.key] or 0) + v
  elseif e.type == "flag" then out.flags[e.key] = true end
end

--- talents = { id = rank }; ctx = { low_health = bool }; extra = list of effects with their value
--- `v` (relics, sets). Returns { mods, dmg, val, flags }.
function Stats.total(cfg, talents, ctx, extra)
  local out = { mods = {}, dmg = {}, val = {}, flags = {} }
  local ids = {}
  for id in pairs(talents) do ids[#ids + 1] = id end
  table.sort(ids)
  local nodes = {}
  for _, n in ipairs(cfg.nodes) do nodes[n.id] = n end
  for _, id in ipairs(ids) do
    local node, rank = nodes[id], talents[id]
    if node and rank > 0 then
      for _, e in ipairs(node.effects) do
        if not e.when or ctx[e.when] then
          if e.type == "val" and type(e.v) == "table" then out.val[e.key] = value(e, rank)
          else add(out, e, e.type == "flag" and 0 or value(e, rank)) end
        end
      end
    end
  end
  for _, e in ipairs(extra or {}) do add(out, e, e.v or 0) end
  return out
end

--- Lowest value the engine accepts (uint32 bonuses: 0; running speed: -1, documented). The
--- health bonus refuses negative values too (checked in game): maluses on health are scripted.
Stats.MIN = {
  character_health_bonus = 0, character_running_speed_modifier = -1,
  character_crafting_speed_modifier = -1, character_build_distance_bonus = 0, character_reach_distance_bonus = 0,
  character_inventory_slots_bonus = 0, character_item_pickup_distance_bonus = 0,
  character_loot_pickup_distance_bonus = 0, character_maximum_following_robot_count_bonus = 0,
}

--- Applies `target` modifiers on `control` (a LuaControl or a table). Returns the new applied table:
--- the share really applied, which differs from the target only when a value hits its minimum
--- (the other mods' share is kept either way: value = current - applied + target, clamped).
function Stats.apply(control, applied, target)
  local new = {}
  for _, m in ipairs(Stats.MODIFIERS) do
    local a, t = applied[m] or 0, target[m] or 0
    local share = a
    if a ~= t then
      local others = control[m] - a
      local v = math.max(Stats.MIN[m], others + t)
      control[m] = v
      share = v - others
    end
    if share ~= 0 then new[m] = share end
  end
  return new
end

return Stats
