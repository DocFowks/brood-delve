local T = require("lib.t")
local hcfg = require("prototypes.config.heat")
local ccfg = require("prototypes.config.codex")
local acfg = require("prototypes.config.adaptation")
local lcfg = require("prototypes.config.lair_affixes")
local H = require("scripts.meta.heat")
local C = require("scripts.meta.codex")
local A = require("scripts.meta.adapt")

T.suite("meta (M8)")

T.it("12 pressures, known affixes, heat 0..18", function()
  T.eq(#hcfg.pressures, 12)
  local all = {}
  for _, p in ipairs(hcfg.pressures) do
    all[#all + 1] = p.id
    if p.affix then T.truthy(lcfg.affixes[p.affix], p.affix) end
  end
  T.eq(H.total(hcfg, all), 18)
  T.eq(H.total(hcfg, {}), 0)
  T.eq(H.total(hcfg, { "swarm", "swarm", "nope" }), 1)
end)

T.it("pressures force affixes and drop incompatible rolled ones", function()
  local out = H.affixes(hcfg, lcfg, { "engineers_paradise", "bounty", "darkness" }, { "no_construction", "darkness" })
  local set = {}
  for _, a in ipairs(out) do T.truthy(not set[a], "dup " .. a); set[a] = true end
  T.truthy(set.no_construction and set.darkness and set.bounty)
  T.truthy(not set.engineers_paradise, "incompatible dropped")
end)

T.it("heat multipliers and pressure values", function()
  local r, x, il = H.mults(hcfg, 10)
  T.truthy(math.abs(r - 2) < 1e-9 and math.abs(x - 1.8) < 1e-9); T.eq(il, 2)
  T.eq(H.value(hcfg, { "swarm" }, "swarm", "budget", 1), 1.25)
  T.eq(H.value(hcfg, {}, "swarm", "budget", 1), 1)
  T.truthy(H.has(hcfg, { "no_shrine" }, "no_shrine") and not H.has(hcfg, {}, "no_shrine"))
end)

T.it("codex species, tiers and bonus", function()
  T.eq(C.species(ccfg, "bd-big-biter-elite"), "big-biter")
  T.eq(C.species(ccfg, "bd-medium-spitter-adapt-fire"), "medium-spitter")
  T.eq(C.species(ccfg, "small-biter"), "small-biter")
  T.eq(C.tier(ccfg, 24), 0); T.eq(C.tier(ccfg, 25), 1); T.eq(C.tier(ccfg, 2500), 4)
  T.truthy(math.abs(C.bonus(ccfg, 500) - 0.06) < 1e-9)
end)

T.it("hall keeps the best heat per lair, top sorted", function()
  local hall = {}
  T.truthy(C.record(hall, 3, 4, 100, { "a" }))
  T.truthy(not C.record(hall, 3, 2, 200, { "b" }))
  T.truthy(C.record(hall, 3, 6, 300, { "c" }))
  C.record(hall, 5, 6, 50, { "d" }); C.record(hall, 7, 1, 10, { "e" })
  local top = C.top(hall, 2)
  T.eq(#top, 2); T.eq(top[1].lair, 5); T.eq(top[2].lair, 3)
end)

T.it("party factor", function()
  T.eq(C.party(0.6, 1), 1); T.truthy(math.abs(C.party(0.6, 3) - 2.2) < 1e-9); T.eq(C.party(0.6, 0), 1)
end)

T.it("adaptation: threshold, dominant share, decay, mirror", function()
  local t = {}
  A.add(t, "fire", acfg.threshold - 1)
  T.eq(A.pick(acfg, t), nil)
  A.add(t, "fire", 2)
  T.eq(A.pick(acfg, t), "fire")
  A.add(t, "physical", acfg.threshold * 2)
  T.eq(A.pick(acfg, t), "physical")
  A.add(t, "laser", acfg.threshold * 3)
  A.add(t, "acid", acfg.threshold * 3)
  T.eq(A.pick(acfg, t), nil) -- the dominant type (laser 3) is under 40 % of the total (8+)
  T.eq(A.pick(acfg, {}, true), acfg.mirror.default)
  local d = { fire = 100, acid = 1 }
  A.decay(acfg, d)
  T.truthy(math.abs(d.fire - 97) < 1e-9 and d.acid == nil)
  T.eq(A.variant(acfg, "big-biter", "fire"), "bd-big-biter-adapt-fire")
  T.eq(A.variant(acfg, "big-worm-turret", "fire"), nil)
end)
