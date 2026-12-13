local T = require("lib.t")
local LR = require("scripts.lair.lifecycle_rules")

local cfg = { growth_base = 100, growth_exp = 1, raging_tier_gain = 2, raging_total = 1000, max_tier = 5 }

local function lair(over)
  local l = { state = "awake", tier = 1, initial_tier = 1, absorbed = 0, absorbed_total = 0 }
  for k, v in pairs(over or {}) do l[k] = v end
  return l
end

T.suite("lifecycle_rules")

T.it("charting wakes only dormant lairs", function()
  local l = lair({ state = "dormant" })
  T.eq(LR.on_charted(l), true); T.eq(l.state, "awake")
  T.eq(LR.on_charted(l), false)
  local c = lair({ state = "cleared" })
  T.eq(LR.on_charted(c), false); T.eq(c.state, "cleared")
end)

T.it("growth threshold scales with tier", function()
  T.eq(LR.threshold(1, cfg), 100)
  T.eq(LR.threshold(3, cfg), 300)
end)

T.it("absorbing below the threshold changes nothing", function()
  local l = lair()
  local ev = LR.absorb(l, 99, cfg)
  T.eq(#ev, 0); T.eq(l.tier, 1); T.eq(l.state, "awake"); T.eq(l.absorbed, 99); T.eq(l.absorbed_total, 99)
end)

T.it("reaching the threshold grows one tier and swells", function()
  local l = lair()
  local ev = LR.absorb(l, 130, cfg)
  T.same(ev, { "tier_up" }); T.eq(l.tier, 2); T.eq(l.state, "swelling"); T.eq(l.absorbed, 30)
end)

T.it("large absorption can grow several tiers then rage", function()
  local l = lair()
  local ev = LR.absorb(l, 100 + 200 + 5, cfg) -- tier 1->2 (100), 2->3 (200)
  T.same(ev, { "tier_up", "tier_up", "raging" })
  T.eq(l.tier, 3); T.eq(l.state, "raging"); T.eq(l.absorbed, 5)
end)

T.it("total absorption alone can trigger raging", function()
  local l = lair({ tier = 5, initial_tier = 5, state = "awake" }) -- at max tier: no growth
  local ev = LR.absorb(l, 1000, cfg)
  T.same(ev, { "raging" }); T.eq(l.tier, 5); T.eq(l.state, "raging")
end)

T.it("tier never exceeds max_tier", function()
  local l = lair({ tier = 4, initial_tier = 4 })
  LR.absorb(l, 1e6, cfg)
  T.eq(l.tier, 5)
end)

T.it("dormant, cleared and removed lairs ignore pollution", function()
  for _, s in ipairs({ "dormant", "cleared", "removed" }) do
    local l = lair({ state = s })
    T.eq(#LR.absorb(l, 1e6, cfg), 0); T.eq(l.tier, 1); T.eq(l.absorbed, 0)
  end
end)

T.it("raging stays raging when growing further", function()
  local l = lair({ state = "raging", tier = 3, initial_tier = 1 })
  local ev = LR.absorb(l, 300, cfg)
  T.same(ev, { "tier_up" }); T.eq(l.state, "raging")
end)

T.it("debug state changes are validated", function()
  local l = lair()
  T.eq(LR.set_state(l, "cleared"), true); T.eq(l.state, "cleared")
  T.raises(function() LR.set_state(l, "nonsense") end, "unknown")
  local r = lair({ state = "removed" })
  T.raises(function() LR.set_state(r, "awake") end, "removed")
end)

T.it("active states are the ones that absorb pollution", function()
  T.eq(LR.is_active("awake"), true); T.eq(LR.is_active("swelling"), true); T.eq(LR.is_active("raging"), true)
  T.eq(LR.is_active("dormant"), false); T.eq(LR.is_active("cleared"), false)
end)
