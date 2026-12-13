-- Boss state machine (pure). F.step(cfg, st, input) -> actions; input = { tick, hp (0..1), sacs, pylons }.
-- Actions: { kind = sacs|sac_spawn|charge|enrage|acid_pool|retreat_on|retreat_off|satellites|burrow|
--            pylons|shield_off|adds|hazard|elites, n = count }. st.invulnerable: damage is healed back.
local Rng = require("scripts.core.rng")
local hash = require("scripts.core.hash")

local F = {}

local function sorted(t)
  local out = {}
  for k in pairs(t) do out[#out + 1] = k end
  table.sort(out)
  return out
end

--- Boss and two mechanics for a theme (deterministic for the seed).
function F.pick(cfg, theme, seed)
  local rng = Rng.new(hash.combine(seed, "boss"))
  local list = {}
  for _, id in ipairs(sorted(cfg.bosses)) do
    local w = cfg.bosses[id].themes[theme]
    if w then list[#list + 1] = { id = id, w = w } end
  end
  if #list == 0 then list[1] = { id = sorted(cfg.bosses)[1], w = 1 } end
  local id = rng:weighted(list, "w").id
  local mechs = {}
  for _ = 1, 2 do
    local pool = {}
    for _, m in ipairs(sorted(cfg.mechanics)) do
      local def = cfg.mechanics[m]
      if not (def.incompatible_with or {})[id] and m ~= mechs[1] then pool[#pool + 1] = { id = m, w = def.weight } end
    end
    mechs[#mechs + 1] = rng:weighted(pool, "w").id
  end
  return id, mechs
end

function F.hp_mult(cfg, tier) return cfg.hp.base + cfg.hp.per_tier * (tier - 1) end

function F.new(cfg, id, mechs, tick)
  local has = {}
  for _, m in ipairs(mechs) do has[m] = true end
  return { id = id, mechs = mechs, has = has, start = tick, last = {}, done = {}, invulnerable = false,
           shield = false, retreat_until = nil, started = false }
end

local function every(st, key, period, tick)
  local last = st.last[key]
  if not last then st.last[key] = tick; return false end
  if tick - last >= period then st.last[key] = tick; return true end
  return false
end

local function once(st, key)
  if st.done[key] then return false end
  st.done[key] = true
  return true
end

function F.step(cfg, st, input)
  local out = {}
  local function act(kind, n) out[#out + 1] = { kind = kind, n = n } end
  local tick, hp = input.tick, input.hp
  local def = cfg.bosses[st.id]
  local sig = def.signature
  local t = tick - st.start
  if not st.started then
    st.started = true
    if st.id == "broodmother" then act("sacs", sig.sacs)
    elseif st.id == "worm_tyrant" then act("satellites", sig.satellites)
    elseif st.id == "corrupted_core" then
      act("pylons", sig.pylons)
      st.shield, st.invulnerable = true, true
      st.pylons_seen = false
    end
  end
  -- signatures
  if st.id == "broodmother" then
    if (input.sacs or 0) > 0 and every(st, "sac", sig.sac_period, tick) then act("sac_spawn", input.sacs) end
  elseif st.id == "behemoth_alpha" then
    if every(st, "charge", sig.charge_period, tick) then act("charge", 1) end
    if hp < sig.enrage_below and once(st, "enrage") then act("enrage", 1) end
  elseif st.id == "acid_queen" then
    if not st.retreat_until and every(st, "pool", sig.pool_period, tick) then act("acid_pool", sig.pools) end
    if hp <= sig.retreat_at and once(st, "retreat") then
      st.retreat_until = tick + sig.retreat_ticks
      st.invulnerable = true
      act("retreat_on", sig.retreat_adds)
    elseif st.retreat_until and tick >= st.retreat_until then
      st.retreat_until = nil
      st.invulnerable = st.shield
      act("retreat_off", 1)
    end
  elseif st.id == "worm_tyrant" then
    for i, at in ipairs(sig.burrow_at) do
      if hp <= at and once(st, "burrow" .. i) then act("burrow", 1) end
    end
  end
  -- mechanics
  local M = cfg.mechanics
  if st.has.shield_phase and hp <= M.shield_phase.at and once(st, "shield_phase") then
    act("pylons", M.shield_phase.pylons)
    st.shield, st.invulnerable, st.pylons_seen = true, true, false
  end
  if st.shield then
    if (input.pylons or 0) > 0 then st.pylons_seen = true
    elseif st.pylons_seen then
      st.shield = false
      st.invulnerable = st.retreat_until ~= nil
      act("shield_off", 1)
    end
  end
  if st.has.adds_waves and every(st, "adds", M.adds_waves.period, tick) then act("adds", 1) end
  if st.has.arena_hazard and every(st, "hazard", M.arena_hazard.period, tick) then act("hazard", M.arena_hazard.count) end
  if st.has.summon_elites then
    for i, at in ipairs(M.summon_elites.at) do
      if hp <= at and once(st, "elites" .. i) then act("elites", M.summon_elites.count) end
    end
  end
  if st.has.enrage_timer and t >= M.enrage_timer.ticks and once(st, "enrage") then act("enrage", 1) end
  return out
end

return F
