local T = require("lib.t")
local D = require("scripts.rpg.damage_rules")

T.suite("damage rules")

local dmg = { all = 0.4, elite = 0.3, explosion = 0.15, turret = 0.5, companion = 1 }
local function near(a, b) return math.abs(a - b) < 1e-9 end

T.it("bonus by source and target", function()
  T.truthy(near(D.bonus(dmg, { source = "character" }), 0.4))
  T.truthy(near(D.bonus(dmg, { source = "character", elite = true }), 0.7))
  T.truthy(near(D.bonus(dmg, { source = "character", explosion = true }), 0.55))
  T.truthy(near(D.bonus(dmg, { source = "turret", in_dungeon = true }), 0.5))
  T.eq(D.bonus(dmg, { source = "turret", in_dungeon = false }), 0)
  T.truthy(near(D.bonus(dmg, { source = "companion" }), 1))
  T.eq(D.bonus({}, { source = "character", elite = true }), 0)
end)

T.it("reentrance guard: the damage dealt inside the handler is ignored", function()
  local calls, extra = 0, 0
  local handler
  handler = D.guarded(function(amount)
    calls = calls + 1
    extra = extra + amount * 0.5
    handler(amount * 0.5) -- the engine fires the event again for the extra damage
  end)
  handler(100)
  T.eq(calls, 1)
  T.eq(extra, 50)
  handler(10)
  T.eq(calls, 2, "guard released after the call")
end)
