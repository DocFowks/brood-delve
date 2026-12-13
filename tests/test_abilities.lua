local T = require("lib.t")
local A = require("scripts.rpg.abilities")

T.suite("abilities")

T.it("mask: duration, cooldown, break", function()
  local s = {}
  T.truthy(A.use(s, "mask", 100, 600, 5400))
  T.truthy(A.active(s, "mask", 500))
  T.truthy(not A.use(s, "mask", 200, 600, 5400), "on cooldown")
  A.stop(s, "mask", 300)
  T.truthy(not A.active(s, "mask", 301))
  T.eq(A.ready_in(s, "mask", 301), 5400 - 1)
  T.truthy(A.use(s, "mask", 300 + 5400, 600, 5400))
end)

T.it("expiry starts the cooldown at its end", function()
  local s = {}
  A.use(s, "mask", 0, 600, 1000)
  T.truthy(not A.active(s, "mask", 600))
  T.eq(A.ready_in(s, "mask", 600), 1000)
end)

T.it("companions: the oldest is released past the limit", function()
  local list = {}
  T.eq(A.add_companion(list, 11, 2), nil)
  T.eq(A.add_companion(list, 12, 2), nil)
  T.eq(A.add_companion(list, 13, 2), 11)
  T.same(list, { 12, 13 })
end)

T.it("recall: once per run", function()
  local s = {}
  T.truthy(A.recall(s, "4:2"))
  T.truthy(not A.recall(s, "4:2"))
  T.truthy(A.recall(s, "4:3"))
end)
