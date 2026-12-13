local T = require("lib.t")
local Death = require("scripts.dungeon.death_rules")

T.suite("death")

local stacks = { { name = "iron-plate", count = 7 }, { name = "grenade", count = 1 }, { name = "steel-plate", count = 10 } }

T.it("echo_cache keeps the whole satchel", function()
  local kept, lost = Death.penalty("echo_cache", stacks)
  T.deep(kept, stacks)
  T.deep(lost, {})
end)

T.it("lose_half loses floor(count / 2) of each stack", function()
  local kept, lost = Death.penalty("lose_half", stacks)
  T.deep(kept, { { name = "iron-plate", count = 4 }, { name = "grenade", count = 1 }, { name = "steel-plate", count = 5 } })
  T.deep(lost, { { name = "iron-plate", count = 3 }, { name = "steel-plate", count = 5 } })
end)

T.it("hardcore_reset loses the satchel", function()
  local kept, lost = Death.penalty("hardcore_reset", stacks)
  T.deep(kept, {})
  T.deep(lost, stacks)
end)

T.it("unknown mode is an error", function()
  T.raises(function() Death.penalty("nope", stacks) end, "mode")
end)
