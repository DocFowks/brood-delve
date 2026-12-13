-- Pure deterministic PRNG: xoshiro128** seeded with splitmix32. No Factorio API.
-- Instances are plain objects; persist them with get_state()/from_state() (a plain array of 4 u32),
-- never by storing the object itself in `storage`.
local hash = require("scripts.core.hash")

local mul32, bxor, lshift, rshift, lrotate = hash.mul32, hash.bxor, hash.lshift, hash.rshift, hash.lrotate
local TWO32 = 4294967296

local Rng = {}
Rng.__index = Rng

local function new_from(s0, s1, s2, s3)
  return setmetatable({ s0, s1, s2, s3 }, Rng)
end

--- Creates a generator from any integer seed (normalized to u32).
function Rng.new(seed)
  if type(seed) ~= "number" or seed ~= math.floor(seed) then
    error("[brood-delve] rng: seed must be an integer, got " .. tostring(seed), 2)
  end
  local x, st = seed % TWO32, {}
  for i = 1, 4 do
    x = (x + 0x9e3779b9) % TWO32
    local z = mul32(bxor(x, rshift(x, 16)), 0x85ebca6b)
    z = mul32(bxor(z, rshift(z, 13)), 0xc2b2ae35)
    st[i] = bxor(z, rshift(z, 16))
  end
  if st[1] == 0 and st[2] == 0 and st[3] == 0 and st[4] == 0 then st[1] = 1 end
  return new_from(st[1], st[2], st[3], st[4])
end

--- Restores a generator from get_state().
function Rng.from_state(state)
  if type(state) ~= "table" or #state ~= 4 then
    error("[brood-delve] rng: invalid state (expected 4 u32)", 2)
  end
  if state[1] == 0 and state[2] == 0 and state[3] == 0 and state[4] == 0 then
    error("[brood-delve] rng: invalid state (all zero)", 2)
  end
  return new_from(state[1], state[2], state[3], state[4])
end

function Rng:get_state()
  return { self[1], self[2], self[3], self[4] }
end

function Rng:u32()
  local s0, s1, s2, s3 = self[1], self[2], self[3], self[4]
  local result = mul32(lrotate(mul32(s1, 5), 7), 9)
  local t = lshift(s1, 9)
  s2 = bxor(s2, s0)
  s3 = bxor(s3, s1)
  s1 = bxor(s1, s2)
  s0 = bxor(s0, s3)
  s2 = bxor(s2, t)
  s3 = lrotate(s3, 11)
  self[1], self[2], self[3], self[4] = s0, s1, s2, s3
  return result
end

--- Uniform float in [0, 1).
function Rng:float()
  return self:u32() / TWO32
end

--- Unbiased integer in [lo, hi] (rejection sampling).
function Rng:int(lo, hi)
  if hi < lo then error("[brood-delve] rng:int: hi < lo (" .. lo .. ", " .. hi .. ")", 2) end
  local n = hi - lo + 1
  local limit = TWO32 - (TWO32 % n)
  local r = self:u32()
  while r >= limit do r = self:u32() end
  return lo + r % n
end

function Rng:chance(p)
  return self:float() < p
end

function Rng:pick(list)
  if #list == 0 then error("[brood-delve] rng:pick: empty list", 2) end
  return list[self:int(1, #list)]
end

--- Picks an entry proportionally to entry[key] (or key(entry) when key is a function).
function Rng:weighted(entries, key)
  local get = type(key) == "function" and key or function(e) return e[key] end
  local total = 0
  for _, e in ipairs(entries) do
    local w = get(e)
    if type(w) ~= "number" or w < 0 then
      error("[brood-delve] rng:weighted: invalid weight " .. tostring(w), 2)
    end
    total = total + w
  end
  if total <= 0 then error("[brood-delve] rng:weighted: total weight must be > 0", 2) end
  local r, acc = self:float() * total, 0
  for _, e in ipairs(entries) do
    acc = acc + get(e)
    if r < acc then return e end
  end
  -- Float rounding fallback: last entry with a positive weight.
  for i = #entries, 1, -1 do
    if get(entries[i]) > 0 then return entries[i] end
  end
end

--- In-place Fisher-Yates shuffle; returns the list.
function Rng:shuffle(list)
  for i = #list, 2, -1 do
    local j = self:int(1, i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

return Rng
