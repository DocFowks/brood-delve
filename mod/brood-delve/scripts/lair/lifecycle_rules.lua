-- Pure lair state machine (no Factorio API). States: dormant, awake, swelling, raging, cleared, removed.
local LR = {}

local STATES = { dormant = true, awake = true, swelling = true, raging = true, cleared = true, removed = true,
                 outpost = true, purged = true } -- M7: claimed (Ichor outpost) / purged (entrance gone)
local ACTIVE = { awake = true, swelling = true, raging = true }

function LR.is_active(state) return ACTIVE[state] == true end

--- Pollution needed to gain the next tier. cfg = {growth_base, growth_exp}
function LR.threshold(tier, cfg)
  return cfg.growth_base * tier ^ cfg.growth_exp
end

--- First charting by a player force. Returns true if the lair woke up.
function LR.on_charted(lair)
  if lair.state ~= "dormant" then return false end
  lair.state = "awake"
  return true
end

--- Adds absorbed pollution and applies growth. Returns the list of events ("tier_up", "raging").
--- cfg = {growth_base, growth_exp, raging_tier_gain, raging_total, max_tier}
function LR.absorb(lair, amount, cfg)
  local events = {}
  if not ACTIVE[lair.state] or amount <= 0 then return events end
  lair.absorbed = lair.absorbed + amount
  lair.absorbed_total = lair.absorbed_total + amount
  while lair.tier < cfg.max_tier do
    local need = LR.threshold(lair.tier, cfg)
    if lair.absorbed < need then break end
    lair.absorbed = lair.absorbed - need
    lair.tier = lair.tier + 1
    if lair.state == "awake" then lair.state = "swelling" end
    events[#events + 1] = "tier_up"
  end
  if lair.state ~= "raging"
    and (lair.tier >= lair.initial_tier + cfg.raging_tier_gain or lair.absorbed_total >= cfg.raging_total) then
    lair.state = "raging"
    events[#events + 1] = "raging"
  end
  return events
end

--- Debug/admin state change. Errors on unknown states or removed lairs.
function LR.set_state(lair, state)
  if not STATES[state] then error("[brood-delve] lifecycle: unknown state '" .. tostring(state) .. "'", 2) end
  if lair.state == "removed" then error("[brood-delve] lifecycle: lair is removed", 2) end
  lair.state = state
  return true
end

return LR
