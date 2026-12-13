-- Lair state effects: waking, growth from pollution (round-robin passes), debug state changes.
local Echo = require("scripts.dungeon.echo")
local cfg = require("prototypes.config.lairs")
local LR = require("scripts.lair.lifecycle_rules")
local P = require("scripts.lair.params")
local Guards = require("scripts.lair.guards")
local Visual = require("scripts.lair.visual")
local Registry = require("scripts.lair.registry")
local Log = require("scripts.core.log")
local Sound = require("scripts.core.sound")

local Lifecycle = {}

function Lifecycle.wake(lair)
  Guards.spawn(lair, Guards.budget(lair.tier))
  Sound.at(game.surfaces[lair.surface_index], lair.position, "lair_awaken")
  Visual.update_light(lair)
  Log.debug("lair " .. lair.id .. " awake (T" .. lair.tier .. " " .. lair.theme .. ")")
end

function Lifecycle.apply_events(lair, events)
  if #events == 0 then return end
  for _, ev in ipairs(events) do
    if ev == "tier_up" then
      Guards.spawn(lair, Guards.budget(lair.tier) - Guards.budget(lair.tier - 1))
    end
    Log.debug("lair " .. lair.id .. " " .. ev .. " -> T" .. lair.tier .. " " .. lair.state)
  end
  Visual.update_light(lair)
  Visual.refresh_tags(lair)
end

function Lifecycle.feed(lair, amount)
  local events = LR.absorb(lair, amount, P.growth())
  Lifecycle.apply_events(lair, events)
  return events
end

--- Charting by a player force: wake + tag.
function Lifecycle.on_charted(lair, force)
  if lair.state == "removed" then return end
  if LR.on_charted(lair) then Lifecycle.wake(lair) end
  Visual.tag_for(lair, force)
end

function Lifecycle.set_state(lair, state)
  local previous = lair.state
  LR.set_state(lair, state)
  if state == "cleared" then Guards.clear(lair) end
  if previous == "dormant" and LR.is_active(state) then Guards.spawn(lair, Guards.budget(lair.tier)) end
  Visual.update_light(lair)
  Visual.refresh_tags(lair)
end

function Lifecycle.mark_removed(lair)
  lair.state = "removed"
  Visual.destroy(lair)
  Echo.on_lair_removed(lair)
  Log.info("lair " .. lair.id .. " entrance destroyed externally, lair removed")
end

-- Growth passes ------------------------------------------------------------------

function Lifecycle.start_pass()
  local ids = {}
  for id, lair in pairs(storage.lairs) do
    if LR.is_active(lair.state) then ids[#ids + 1] = id end
  end
  table.sort(ids)
  storage.growth_pass = (#ids > 0) and { ids = ids, i = 1 } or nil
end

--- Processes up to lairs_per_tick lairs of the running pass.
function Lifecycle.step_pass()
  local pass = storage.growth_pass
  if not pass then return end
  local factor = cfg.growth.absorb_factor
  local last = math.min(#pass.ids, pass.i + cfg.growth.lairs_per_tick - 1)
  for k = pass.i, last do
    local lair = Registry.get(pass.ids[k])
    if lair and LR.is_active(lair.state) and lair.entity and lair.entity.valid then
      local surface = lair.entity.surface
      Lifecycle.feed(lair, surface.get_pollution(lair.position) * factor)
    end
  end
  pass.i = last + 1
  if pass.i > #pass.ids then storage.growth_pass = nil end
end

return Lifecycle
