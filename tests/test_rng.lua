local T = require("lib.t")
local Rng = require("scripts.core.rng")
local V = require("scripts.core.selftest_vectors")

T.suite("rng")

T.it("seeding matches reference state", function()
  for _, v in ipairs(V.rng_seed_state) do T.same(Rng.new(v.seed):get_state(), v.expected) end
end)

T.it("u32 stream matches reference vectors", function()
  for _, v in ipairs(V.rng_u32) do
    local r, out = Rng.new(v.seed), {}
    for i = 1, #v.expected do out[i] = r:u32() end
    T.same(out, v.expected, "seed " .. v.seed)
  end
end)

T.it("int matches reference dice rolls", function()
  for _, v in ipairs(V.rng_dice) do
    local r, out = Rng.new(v.seed), {}
    for i = 1, #v.expected do out[i] = r:int(v.lo, v.hi) end
    T.same(out, v.expected)
  end
end)

T.it("int stays in bounds, handles negatives and single values", function()
  local r = Rng.new(7)
  for _ = 1, 2000 do
    local x = r:int(-3, 4)
    T.truthy(x >= -3 and x <= 4 and x == math.floor(x), "out of bounds " .. x)
  end
  T.eq(r:int(5, 5), 5)
  T.raises(function() r:int(3, 2) end, "lo")
end)

T.it("float is in [0,1)", function()
  local r = Rng.new(99)
  for _ = 1, 2000 do
    local f = r:float()
    T.truthy(f >= 0 and f < 1, "float " .. f)
  end
end)

T.it("chance respects extremes", function()
  local r = Rng.new(5)
  for _ = 1, 200 do
    T.eq(r:chance(0), false)
    T.eq(r:chance(1), true)
  end
end)

T.it("state round-trips (storage-safe plain table)", function()
  local a = Rng.new(2024)
  a:u32(); a:u32()
  local state = a:get_state()
  T.eq(getmetatable(state), nil)
  local b = Rng.from_state(state)
  for _ = 1, 10 do T.eq(a:u32(), b:u32()) end
  T.raises(function() Rng.from_state({ 1, 2, 3 }) end, "state")
  T.raises(function() Rng.from_state({ 0, 0, 0, 0 }) end, "state")
end)

T.it("pick and shuffle are deterministic and complete", function()
  local list = { "a", "b", "c", "d", "e" }
  local r1, r2 = Rng.new(11), Rng.new(11)
  T.eq(r1:pick(list), r2:pick(list))
  local s1, s2 = r1:shuffle({ 1, 2, 3, 4, 5, 6 }), r2:shuffle({ 1, 2, 3, 4, 5, 6 })
  T.same(s1, s2)
  table.sort(s1)
  T.same(s1, { 1, 2, 3, 4, 5, 6 })
  T.raises(function() r1:pick({}) end, "empty")
end)

T.it("weighted follows weights and rejects invalid totals", function()
  local r = Rng.new(3)
  local entries = { { id = "rare", w = 1 }, { id = "common", w = 9 }, { id = "never", w = 0 } }
  local counts = { rare = 0, common = 0, never = 0 }
  for _ = 1, 10000 do
    local e = r:weighted(entries, "w")
    counts[e.id] = counts[e.id] + 1
  end
  T.eq(counts.never, 0)
  T.truthy(counts.rare > 800 and counts.rare < 1200, "rare=" .. counts.rare)
  T.raises(function() r:weighted({ { w = 0 } }, "w") end, "weight")
  T.raises(function() r:weighted({ { w = -1 }, { w = 2 } }, "w") end, "weight")
end)
