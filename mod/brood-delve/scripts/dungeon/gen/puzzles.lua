-- Key-room puzzles (pure): hive lock codes and their clues, Decipher, power socket needs.
local Rng = require("scripts.core.rng")
local hash = require("scripts.core.hash")

local P = {}

local K = 4096

function P.signal_count(cfg, tier)
  local n = 1
  for _, s in ipairs(cfg.lock.signals) do if tier >= s.min_tier then n = s.n end end
  return n
end

function P.max_value(cfg, tier)
  local v = cfg.lock.value
  return math.max(v.min, math.min(v.max, math.floor(v.base + v.per_tier * tier)))
end

--- Codes of a lock: list of codes (two in a row from sequence_tier), each { { signal, value } }.
function P.lock_codes(cfg, seed, tier)
  local rng = Rng.new(hash.combine(seed, "lock"))
  local n, hi = P.signal_count(cfg, tier), P.max_value(cfg, tier)
  local codes = {}
  for _ = 1, tier >= cfg.lock.sequence_tier and 2 or 1 do
    local pool = {}
    for i = 1, cfg.lock.glyphs do pool[i] = i end
    local code = {}
    for _ = 1, n do
      local g = table.remove(pool, rng:int(1, #pool))
      code[#code + 1] = { signal = ("%s%02d"):format(cfg.lock.signal_prefix, g), value = rng:int(cfg.lock.value.min, hi) }
    end
    codes[#codes + 1] = code
  end
  return codes
end

--- signals = { [name] = count } read on the lock. Exact values on the code's glyphs.
function P.matches(code, signals)
  for _, s in ipairs(code) do
    if (signals[s.signal] or 0) ~= s.value then return false end
  end
  return true
end

--- Signals revealed by Decipher at `rank`.
function P.decipher(cfg, code, rank)
  local n = rank > 0 and (cfg.lock.decipher[rank] or cfg.lock.decipher[#cfg.lock.decipher]) or 0
  local out = {}
  for i = 1, math.min(n, #code) do out[i] = code[i] end
  return out
end

--- Clue marks: each glyph drawn `value` times on the floor. floor = { [y*K+x] = true }.
function P.glyph_marks(cfg, code, floor, seed)
  local keys = {}
  for k in pairs(floor) do keys[#keys + 1] = k end
  table.sort(keys)
  local rng = Rng.new(hash.combine(seed, "glyphs"))
  local g = cfg.lock.glyph
  local marks = {}
  local function free(x, y)
    for _, m in ipairs(marks) do
      if (m.x - x) ^ 2 + (m.y - y) ^ 2 < g.spacing * g.spacing then return false end
    end
    return true
  end
  for _, s in ipairs(code) do
    for _ = 1, s.value do
      for _ = 1, 60 do
        local k = keys[rng:int(1, #keys)]
        local y = math.floor(k / K)
        local x = k - y * K
        if free(x, y) then marks[#marks + 1] = { x = x, y = y, signal = s.signal }; break end
      end
    end
  end
  return marks
end

function P.socket_mj(cfg, tier) return cfg.socket.mj.base + cfg.socket.mj.per_tier * tier end
function P.kill_joules(cfg, max_health) return max_health * cfg.socket.kill_kj_per_hp * 1000 end

return P
