local T = require("lib.t")
local R = require("scripts.combat.weapon_rules")
local cfg = require("prototypes.config.weapons")
local acfg = require("prototypes.config.adaptation")

T.suite("weapon rules")

local function near(a, b) return math.abs(a - b) < 1e-9 end

T.it("config shape", function()
  local seen = {}
  for _, c in pairs(cfg.categories) do T.truthy(not seen[c], "duplicate category " .. c); seen[c] = true end
  for _, id in ipairs({ "chimera", "arc", "shard", "glaive" }) do
    local w = cfg[id]
    T.truthy(w.cooldown > 0 and w.range > 0 and w.magazine > 0, id)
    T.truthy(w.gun and w.ammo, id)
  end
  T.truthy(cfg.arc.falloff > 0 and cfg.arc.falloff <= 1)
  T.truthy(cfg.shard.max >= 2 and cfg.shard.max_shatters_per_tick >= 1)
  for _, r in ipairs(cfg.recipes) do T.truthy(r.time > 0 and #r.ingredients > 0, r.name) end
  local unlocked = {}
  for _, t in ipairs(cfg.techs) do for _, r in ipairs(t.recipes) do unlocked[r] = true end end
  for _, r in ipairs(cfg.recipes) do T.truthy(unlocked[r.name], "no tech unlocks " .. r.name) end
end)

T.it("effective damage follows the engine formula", function()
  T.eq(R.effective(10, nil), 10)
  T.truthy(near(R.effective(10, { decrease = 4, percent = 0.1 }), 5.4))
  T.truthy(near(R.effective(10, { decrease = 0, percent = 0.5 }), 5))
  -- decrease >= amount: 1 / (2 + decrease - amount), then percent
  T.truthy(near(R.effective(6, { decrease = 8, percent = 0 }), 0.25))
  T.truthy(near(R.effective(6, { decrease = 8, percent = 0.5 }), 0.125))
end)

T.it("chimera picks the least resisted type, ties in config order", function()
  local types = acfg.types
  local st = {}
  local t = R.chimera_pick({ physical = { decrease = 4, percent = 0.1 }, explosion = { decrease = 0, percent = 0.3 } },
    st, 1, cfg.chimera, types)
  T.eq(t, "fire") -- first untouched type after physical, explosion
  local t2 = R.chimera_pick({ fire = { decrease = 0, percent = 0.2 }, acid = { decrease = 0, percent = 0.2 },
    physical = { decrease = 0, percent = 0.2 }, explosion = { decrease = 0, percent = 0.2 }, laser = { decrease = 0, percent = 0.2 },
    electric = { decrease = 0, percent = 0.2 }, poison = { decrease = 0, percent = 0.1 } }, {}, 1, cfg.chimera, types)
  T.eq(t2, "poison")
end)

T.it("chimera: armored adds to physical", function()
  local types = { "physical", "laser" }
  local res = { laser = { decrease = 0, percent = 0.2 } }
  T.eq(R.chimera_pick(res, {}, 1, cfg.chimera, types), "physical")
  T.eq(R.chimera_pick(res, {}, 1, cfg.chimera, types, { physical = 0.35 }), "laser")
end)

T.it("chimera: a streak blocks the type for the target", function()
  local types = acfg.types
  local st = {}
  for i = 1, cfg.chimera.streak do T.eq(R.chimera_pick({}, st, i, cfg.chimera, types), "physical") end
  local nxt = R.chimera_pick({}, st, cfg.chimera.streak + 1, cfg.chimera, types)
  T.truthy(nxt ~= "physical", "blocked after the streak")
  -- unblocked after block_ticks
  local later = cfg.chimera.streak + cfg.chimera.block_ticks + 5
  local fresh = {}
  fresh.blocked = st.blocked
  T.eq(R.chimera_pick({}, fresh, later, cfg.chimera, types), "physical")
end)

T.it("chimera: every type blocked frees the oldest block", function()
  local st = { blocked = { physical = 500, laser = 400 } }
  T.eq(R.chimera_pick({}, st, 10, cfg.chimera, { "physical", "laser" }), "laser")
  T.eq(st.blocked.laser, nil)
end)

T.it("chimera: empty resistances give physical", function()
  T.eq(R.chimera_pick({}, {}, 1, cfg.chimera, acfg.types), "physical")
end)

T.it("arc: nearest unhit target in range, stable on ties", function()
  local o = { x = 0, y = 0 }
  local c = { { un = 5, x = 3, y = 0 }, { un = 2, x = 0, y = 3 }, { un = 9, x = 1, y = 0 }, { un = 4, x = 7, y = 0 } }
  T.eq(R.arc_next(o, c, {}, 6).un, 9)
  T.eq(R.arc_next(o, c, { [9] = true }, 6).un, 2)
  T.eq(R.arc_next(o, c, { [9] = true, [2] = true, [5] = true }, 6), nil)
end)

T.it("arc: falloff, wet bonus and one extra jump per chain", function()
  local a = cfg.arc
  local chain = R.arc_chain(a)
  T.truthy(near(R.arc_hit(chain, false, a), a.first))
  T.truthy(near(R.arc_hit(chain, true, a), a.first * a.falloff * a.wet_mult))
  T.eq(chain.max, a.jumps + a.wet_extra_jumps)
  R.arc_hit(chain, true, a) -- wet again: no further extension
  T.eq(chain.max, a.jumps + a.wet_extra_jumps)
  local hits = 3
  while R.arc_more(chain) do R.arc_hit(chain, false, a); hits = hits + 1 end
  T.eq(hits, 1 + a.jumps + a.wet_extra_jumps)
end)

T.it("arc: dry chain hits 1 + jumps targets", function()
  local a = cfg.arc
  local chain, hits = R.arc_chain(a), 0
  while R.arc_more(chain) do R.arc_hit(chain, false, a); hits = hits + 1 end
  T.eq(hits, 1 + a.jumps)
end)

T.it("shards: add, cap, refresh, expire, shatter", function()
  local s = cfg.shard
  local st, shatter
  for i = 1, s.max - 1 do st, shatter = R.shard_add(st, i, s); T.eq(shatter, false) end
  T.eq(st.n, s.max - 1)
  T.eq(st["until"], s.max - 1 + s.ttl)
  st, shatter = R.shard_add(st, s.max, s)
  T.eq(shatter, true)
  T.eq(st.n, s.max)
  -- expired: starts again from 1
  st = R.shard_add({ n = 3, ["until"] = 10 }, 11, s)
  T.eq(st.n, 1)
end)

T.it("shards: shatter and death damage", function()
  local s = cfg.shard
  T.eq(R.shard_shatter_damage(5, s), 5 * s.per_stack)
  T.eq(R.shard_death_damage(s.death.min - 1, s), 0)
  T.eq(R.shard_death_damage(3, s), 3 * s.death.per_stack)
end)

T.it("shards: shatter budget is FIFO and capped", function()
  local q = {}
  for i = 1, 11 do q[#q + 1] = i end
  local now = R.shard_budget(q, 8)
  T.eq(#now, 8)
  T.eq(now[1], 1)
  T.eq(now[8], 8)
  T.eq(#q, 3)
  T.eq(q[1], 9)
  T.eq(#R.shard_budget(q, 8), 3)
  T.eq(#q, 0)
end)

T.it("glaive catch and scaling", function()
  T.eq(R.glaive_catch(cfg.glaive.catch_radius, cfg.glaive), true)
  T.eq(R.glaive_catch(cfg.glaive.catch_radius + 0.01, cfg.glaive), false)
  T.eq(R.scaled(10, nil), 10)
  T.truthy(near(R.scaled(10, 0.2), 12))
end)

T.it("glaive flight: position along the line, clamped at its length", function()
  local f = R.glaive_flight({ x = 0, y = 0 }, { x = 10, y = 0 }, 0.5, 8, 100)
  T.truthy(near(f.dir.x, 1) and near(f.dir.y, 0))
  local p, done = R.glaive_at(f, 104)
  T.truthy(near(p.x, 2) and near(p.y, 0))
  T.eq(done, false)
  p, done = R.glaive_at(f, 200)
  T.truthy(near(p.x, 8))
  T.eq(done, true)
  -- zero-length aim: points nowhere, done at once
  local z = R.glaive_flight({ x = 1, y = 1 }, { x = 1, y = 1 }, 0.5, 5, 0)
  local _, d = R.glaive_at(z, 0)
  T.eq(d, true)
end)
