local T = require("lib.t")
local cfg = require("prototypes.config.bosses")
local F = require("scripts.dungeon.bosses.fsm")

T.suite("bosses")

local THEMES = { "fungal_warren", "acid_wastes", "chitin_depths", "crashed_hulk", "ember_rift", "flooded_burrows" }

T.it("pick: a boss of the theme, two compatible mechanics, deterministic, all drawn", function()
  local seen, mseen = {}, {}
  for seed = 1, 600 do
    local theme = THEMES[seed % 6 + 1]
    local id, mechs = F.pick(cfg, theme, seed)
    T.truthy(cfg.bosses[id].themes[theme], id .. " in " .. theme)
    T.eq(#mechs, 2)
    T.truthy(mechs[1] ~= mechs[2])
    for _, m in ipairs(mechs) do
      T.truthy(not (cfg.mechanics[m].incompatible_with or {})[id], m .. " with " .. id)
      mseen[m] = true
    end
    local id2, m2 = F.pick(cfg, theme, seed)
    T.eq(id2, id); T.deep(m2, mechs)
    seen[id] = true
  end
  for id in pairs(cfg.bosses) do T.truthy(seen[id], "boss never drawn: " .. id) end
  for id in pairs(cfg.mechanics) do T.truthy(mseen[id], "mechanic never drawn: " .. id) end
end)

T.it("hp multiplier grows with the tier", function()
  T.eq(F.hp_mult(cfg, 1), cfg.hp.base)
  T.truthy(F.hp_mult(cfg, 10) > F.hp_mult(cfg, 5))
end)

local function run(id, mechs, script)
  local st = F.new(cfg, id, mechs, 0)
  local log = {}
  for _, s in ipairs(script) do
    for _, a in ipairs(F.step(cfg, st, s)) do log[#log + 1] = a end
  end
  return st, log
end

local function count(log, kind)
  local n = 0
  for _, a in ipairs(log) do if a.kind == kind then n = n + 1 end end
  return n
end

T.it("broodmother: sacs at the start, sacs spawn while alive", function()
  local script = {}
  for t = 0, 3000, 60 do script[#script + 1] = { tick = t, hp = 1, sacs = t < 1500 and 2 or 0 } end
  local _, log = run("broodmother", { "adds_waves", "arena_hazard" }, script)
  T.eq(count(log, "sacs"), 1)
  T.truthy(count(log, "sac_spawn") >= 2)
  T.truthy(count(log, "adds") >= 2)
  T.truthy(count(log, "hazard") >= 5)
end)

T.it("behemoth alpha: charges, enrage once under 30 %", function()
  local script = {}
  for t = 0, 2400, 60 do script[#script + 1] = { tick = t, hp = 1 - t / 2400 } end
  local _, log = run("behemoth_alpha", { "summon_elites", "adds_waves" }, script)
  T.truthy(count(log, "charge") >= 4)
  T.eq(count(log, "enrage"), 1)
  T.eq(count(log, "elites"), 2)
end)

T.it("acid queen: pools, one retreat (invulnerable, then back)", function()
  local script = {}
  for t = 0, 3000, 30 do script[#script + 1] = { tick = t, hp = t < 600 and 1 or 0.45 } end
  local st, log = run("acid_queen", { "arena_hazard", "enrage_timer" }, script)
  T.truthy(count(log, "acid_pool") >= 5)
  T.eq(count(log, "retreat_on"), 1)
  T.eq(count(log, "retreat_off"), 1)
  T.truthy(not st.invulnerable)
end)

T.it("worm tyrant: satellites, burrows at each threshold once", function()
  local script = {}
  for t = 0, 2000, 60 do script[#script + 1] = { tick = t, hp = 1 - t / 2100 } end
  local _, log = run("worm_tyrant", { "adds_waves", "summon_elites" }, script)
  T.eq(count(log, "satellites"), 1)
  T.eq(count(log, "burrow"), 2)
end)

T.it("corrupted core / shield phase: shielded while pylons live", function()
  local st = F.new(cfg, "corrupted_core", { "adds_waves", "arena_hazard" }, 0)
  local log = F.step(cfg, st, { tick = 0, hp = 1, pylons = 0 })
  T.eq(count(log, "pylons"), 1)
  T.truthy(st.invulnerable)
  F.step(cfg, st, { tick = 60, hp = 1, pylons = 4 })
  T.truthy(st.invulnerable)
  local l2 = F.step(cfg, st, { tick = 120, hp = 1, pylons = 0 })
  T.truthy(not st.invulnerable)
  T.eq(count(l2, "shield_off"), 1)
  local st2 = F.new(cfg, "broodmother", { "shield_phase", "adds_waves" }, 0)
  F.step(cfg, st2, { tick = 0, hp = 1, sacs = 4 })
  T.truthy(not st2.invulnerable)
  local l3 = F.step(cfg, st2, { tick = 60, hp = 0.45, sacs = 4, pylons = 0 })
  T.eq(count(l3, "pylons"), 1); T.truthy(st2.invulnerable)
  F.step(cfg, st2, { tick = 120, hp = 0.45, pylons = 3 })
  T.truthy(st2.invulnerable)
  F.step(cfg, st2, { tick = 180, hp = 0.45, pylons = 0 })
  T.truthy(not st2.invulnerable)
end)

T.it("enrage timer fires once after its delay", function()
  local script = {}
  for t = 0, 4 * 3600, 600 do script[#script + 1] = { tick = t, hp = 1 } end
  local _, log = run("broodmother", { "enrage_timer", "adds_waves" }, script)
  T.eq(count(log, "enrage"), 1)
end)
