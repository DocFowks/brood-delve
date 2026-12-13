-- Signature weapons W1: pure rules (no game API), tested in tests/test_weapon_rules.lua.
-- Resistances are { decrease = number, percent = fraction 0..1 } keyed by damage type.
local R = {}

--- Damage left after one resistance, with the engine's formula.
function R.effective(amount, r)
  if not r then return amount end
  local decrease, percent = r.decrease or 0, math.min(1, r.percent or 0)
  local after = decrease < amount and (amount - decrease) or 1 / (2 + decrease - amount)
  return after * (1 - percent)
end

--- Chimera: the type that deals the most effective damage to a target.
-- resists: type -> resistance. st: the target's state { type, n, blocked = { [type] = until_tick } } (mutated).
-- extra: type -> extra percent (dungeon affixes such as armored). Ties go to the first type of `types`.
function R.chimera_pick(resists, st, tick, c, types, extra)
  st.blocked = st.blocked or {}
  local blocked = st.blocked
  for t, until_tick in pairs(blocked) do if until_tick <= tick then blocked[t] = nil end end
  local open = {}
  for _, t in ipairs(types) do if not blocked[t] then open[#open + 1] = t end end
  if #open == 0 then
    local oldest, at
    for _, t in ipairs(types) do
      if not at or blocked[t] < at then oldest, at = t, blocked[t] end
    end
    blocked[oldest] = nil
    open[1] = oldest
  end
  local best, best_dmg
  for _, t in ipairs(open) do
    local r = resists[t]
    local add = extra and extra[t]
    if add then r = { decrease = r and r.decrease or 0, percent = math.min(1, (r and r.percent or 0) + add) } end
    local d = R.effective(c.base, r)
    if not best_dmg or d > best_dmg then best, best_dmg = t, d end
  end
  if st.type == best then st.n = (st.n or 0) + 1 else st.type, st.n = best, 1 end
  if st.n >= c.streak then
    blocked[best] = tick + c.block_ticks
    st.type, st.n = nil, 0
  end
  st.last = tick
  return best
end

local function dist2(a, b) local dx, dy = a.x - b.x, a.y - b.y; return dx * dx + dy * dy end

--- Arc: nearest candidate { un, x, y } not yet hit, within range of origin; ties to the lowest un.
function R.arc_next(origin, candidates, hit, range)
  local best, bd
  local r2 = range * range
  for _, c in ipairs(candidates) do
    if not hit[c.un] then
      local d = dist2(origin, c)
      if d <= r2 and (not bd or d < bd or (d == bd and c.un < best.un)) then best, bd = c, d end
    end
  end
  return best
end

--- Arc chain state: k = hits done, max = jumps allowed after the first hit.
function R.arc_chain(a) return { k = 0, max = a.jumps, wet_used = false } end

--- Damage of the next hit of the chain; a wet target multiplies it and extends the chain once.
function R.arc_hit(chain, wet, a)
  local dmg = a.first * a.falloff ^ chain.k
  if wet then
    dmg = dmg * a.wet_mult
    if not chain.wet_used then chain.wet_used, chain.max = true, chain.max + a.wet_extra_jumps end
  end
  chain.k = chain.k + 1
  return dmg
end

function R.arc_more(chain) return chain.k < 1 + chain.max end

--- Shards: one more on a target. Returns the state and whether it shatters now.
function R.shard_add(st, tick, s)
  if not st or (st["until"] or 0) < tick then st = { n = 0 } end
  st.n = math.min(s.max, st.n + 1)
  st["until"] = tick + s.ttl
  return st, st.n >= s.max
end

function R.shard_shatter_damage(n, s) return s.per_stack * n end

function R.shard_death_damage(n, s) return n >= s.death.min and s.death.per_stack * n or 0 end

--- Takes at most `cap` items from the head of `queue` (FIFO); the rest stays queued.
function R.shard_budget(queue, cap)
  local now, n = {}, math.min(cap, #queue)
  for i = 1, n do now[i] = queue[i] end
  for i = 1, #queue - n do queue[i] = queue[i + n] end
  for i = #queue, #queue - n + 1, -1 do queue[i] = nil end
  return now
end

function R.glaive_catch(d, g) return d <= g.catch_radius end

--- Glaive flight along a straight line: from, toward `to`, `speed` tiles per tick, `len` tiles, started at t0.
function R.glaive_flight(from, to, speed, len, t0)
  local dx, dy = to.x - from.x, to.y - from.y
  local d = math.sqrt(dx * dx + dy * dy)
  if d < 1e-6 then return { from = from, dir = { x = 0, y = 0 }, speed = speed, len = 0, t0 = t0 } end
  return { from = { x = from.x, y = from.y }, dir = { x = dx / d, y = dy / d }, speed = speed, len = len, t0 = t0 }
end

--- Position of the flight at `tick` and whether it reached its end.
function R.glaive_at(f, tick)
  local s = math.min(f.len, math.max(0, (tick - f.t0) * f.speed))
  return { x = f.from.x + f.dir.x * s, y = f.from.y + f.dir.y * s }, s >= f.len
end

--- Script damage with the force's ammo damage modifier of the weapon's category.
function R.scaled(base, modifier) return base * (1 + (modifier or 0)) end

return R
