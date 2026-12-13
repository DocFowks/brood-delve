-- Active abilities state machine (pure). state[name] = { until_tick, ready_at, cooldown }.
local A = {}

function A.active(s, name, tick)
  local a = s[name]
  return a ~= nil and a.until_tick ~= nil and tick < a.until_tick
end

function A.ready_in(s, name, tick)
  local a = s[name]
  if not a then return 0 end
  local ready = a.ready_at or 0
  if a.until_tick and tick < a.until_tick then ready = a.until_tick + a.cooldown end
  return math.max(0, ready - tick)
end

--- Starts an ability lasting `duration` ticks (0 = instant), then `cooldown`. Returns false when not ready.
function A.use(s, name, tick, duration, cooldown)
  if A.active(s, name, tick) or A.ready_in(s, name, tick) > 0 then return false end
  s[name] = { until_tick = tick + duration, ready_at = tick + duration + cooldown, cooldown = cooldown }
  return true
end

--- Ends an active ability now (mask broken): the cooldown starts now.
function A.stop(s, name, tick)
  local a = s[name]
  if not (a and A.active(s, name, tick)) then return false end
  a.until_tick, a.ready_at = tick, tick + a.cooldown
  return true
end

--- Adds a companion id; returns the released oldest one when past `max`.
function A.add_companion(list, id, max)
  list[#list + 1] = id
  if #list > max then return table.remove(list, 1) end
end

--- Recall: once per run key. Returns true when allowed (and marks it used).
function A.recall(s, run_key)
  if s.recall_run == run_key then return false end
  s.recall_run = run_key
  return true
end

return A
