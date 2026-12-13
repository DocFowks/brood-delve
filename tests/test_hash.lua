local T = require("lib.t")
local hash = require("scripts.core.hash")
local V = require("scripts.core.selftest_vectors")

T.suite("hash")

T.it("fmix matches reference vectors", function()
  for _, v in ipairs(V.fmix) do T.eq(hash.fmix(v.input), v.expected, "fmix(" .. v.input .. ")") end
end)

T.it("string hash matches reference vectors", function()
  for _, v in ipairs(V.hash_string) do T.eq(hash.string(v.input), v.expected, "string('" .. v.input .. "')") end
end)

T.it("combine matches reference vectors", function()
  for _, v in ipairs(V.combine) do T.eq(hash.combine(table.unpack(v.args)), v.expected) end
end)

T.it("combine is deterministic and order-sensitive", function()
  T.eq(hash.combine(7, "x", -3), hash.combine(7, "x", -3))
  T.truthy(hash.combine(1, 2) ~= hash.combine(2, 1))
end)

T.it("results are u32 integers", function()
  for i = -500, 500 do
    local h = hash.combine(i, i * 31)
    T.truthy(h >= 0 and h < 4294967296 and h == math.floor(h), "out of range: " .. h)
  end
end)

T.it("negative and positive inputs differ", function()
  T.truthy(hash.combine(-1) ~= hash.combine(1))
end)

T.it("rejects non-integer numbers and unsupported types", function()
  T.raises(function() hash.combine(1.5) end, "integer")
  T.raises(function() hash.combine({}) end, "unsupported")
  T.raises(function() hash.combine(true) end, "unsupported")
end)

T.it("low byte is roughly uniform over sequential inputs", function()
  local buckets, n = {}, 16000
  for i = 0, 15 do buckets[i] = 0 end
  for i = 1, n do
    local b = hash.combine(i) % 16
    buckets[b] = buckets[b] + 1
  end
  for i = 0, 15 do
    T.truthy(math.abs(buckets[i] - n / 16) < n / 16 * 0.1, "bucket " .. i .. " = " .. buckets[i])
  end
end)
