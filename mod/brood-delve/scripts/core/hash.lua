-- Pure, deterministic 32-bit hashing (Murmur3-style word mixing). No Factorio API.
-- Lua 5.2 numbers are doubles: 32x32 products exceed 2^53, so multiplication is split in 16-bit halves.
local band, bxor, lshift, rshift, lrotate = bit32.band, bit32.bxor, bit32.lshift, bit32.rshift, bit32.lrotate

local TWO32 = 4294967296
local hash = {}

--- (a * b) mod 2^32 for u32 operands, exact in double precision.
function hash.mul32(a, b)
  local a_lo, a_hi = a % 65536, math.floor(a / 65536)
  local b_lo, b_hi = b % 65536, math.floor(b / 65536)
  local cross = (a_hi * b_lo + a_lo * b_hi) % 65536
  return (cross * 65536 + a_lo * b_lo) % TWO32
end
local mul32 = hash.mul32

--- Murmur3 finalizer.
function hash.fmix(h)
  h = bxor(h, rshift(h, 16))
  h = mul32(h, 0x85ebca6b)
  h = bxor(h, rshift(h, 13))
  h = mul32(h, 0xc2b2ae35)
  return bxor(h, rshift(h, 16))
end
local fmix = hash.fmix

--- FNV-1a over UTF-8 bytes, then finalized.
function hash.string(s)
  local h = 0x811C9DC5
  for i = 1, #s do
    h = mul32(bxor(h, s:byte(i)), 16777619)
  end
  return fmix(h)
end

local function normalize(v)
  local t = type(v)
  if t == "number" then
    if v ~= math.floor(v) then
      error("[brood-delve] hash: number must be an integer, got " .. tostring(v), 3)
    end
    return v % TWO32
  elseif t == "string" then
    return hash.string(v)
  end
  error("[brood-delve] hash: unsupported value type '" .. t .. "'", 3)
end

--- Mixes one u32 word into the running hash.
function hash.mix(h, k)
  k = mul32(k, 0xcc9e2d51)
  k = lrotate(k, 15)
  k = mul32(k, 0x1b873593)
  h = lrotate(bxor(h, k), 13)
  return (mul32(h, 5) + 0xe6546b64) % TWO32
end
local mix = hash.mix

--- Hashes a sequence of integers/strings into a u32. Order-sensitive.
function hash.combine(...)
  local n = select("#", ...)
  local h = 0
  for i = 1, n do
    h = mix(h, normalize((select(i, ...))))
  end
  return fmix(bxor(h, n))
end

-- Exported for rng.lua (keeps a single implementation of the bit helpers).
hash.band, hash.bxor, hash.lshift, hash.rshift, hash.lrotate = band, bxor, lshift, rshift, lrotate

return hash
