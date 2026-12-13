local T = require("lib.t")
local cfg = require("prototypes.config.puzzles")
local P = require("scripts.dungeon.gen.puzzles")

T.suite("puzzles")

T.it("lock codes: size by tier, distinct glyphs, values in range, deterministic, sequences", function()
  for tier = 1, 12 do
    for seed = 1, 200 do
      local codes = P.lock_codes(cfg, seed, tier)
      T.deep(codes, P.lock_codes(cfg, seed, tier))
      T.eq(#codes, tier >= cfg.lock.sequence_tier and 2 or 1)
      for _, code in ipairs(codes) do
        T.eq(#code, P.signal_count(cfg, tier))
        local seen = {}
        for _, s in ipairs(code) do
          T.truthy(not seen[s.signal], "duplicate glyph")
          seen[s.signal] = true
          T.truthy(s.signal:match("^bd%-glyph%-%d%d$"), s.signal)
          T.truthy(s.value >= cfg.lock.value.min and s.value <= P.max_value(cfg, tier))
        end
      end
    end
  end
end)

T.it("lock check: exact values on the code's glyphs, other signals ignored", function()
  local code = { { signal = "bd-glyph-03", value = 4 }, { signal = "bd-glyph-07", value = 2 } }
  T.truthy(P.matches(code, { ["bd-glyph-03"] = 4, ["bd-glyph-07"] = 2, ["signal-A"] = 9 }))
  T.truthy(not P.matches(code, { ["bd-glyph-03"] = 4 }))
  T.truthy(not P.matches(code, { ["bd-glyph-03"] = 4, ["bd-glyph-07"] = 3 }))
  T.truthy(not P.matches(code, {}))
end)

T.it("decipher reveals 1, 2, then every signal", function()
  local code = { { signal = "bd-glyph-01", value = 1 }, { signal = "bd-glyph-02", value = 2 }, { signal = "bd-glyph-03", value = 3 } }
  T.eq(#P.decipher(cfg, code, 0), 0)
  T.eq(#P.decipher(cfg, code, 1), 1)
  T.eq(#P.decipher(cfg, code, 2), 2)
  T.eq(#P.decipher(cfg, code, 3), 3)
end)

T.it("glyph marks: one per unit of value, on the floor, deterministic", function()
  local floor = {}
  for y = 10, 40 do for x = 10, 40 do floor[y * 4096 + x] = true end end
  local code = { { signal = "bd-glyph-05", value = 6 }, { signal = "bd-glyph-09", value = 3 } }
  local marks = P.glyph_marks(cfg, code, floor, 77)
  T.eq(#marks, 9)
  T.deep(marks, P.glyph_marks(cfg, code, floor, 77))
  for _, m in ipairs(marks) do T.truthy(floor[m.y * 4096 + m.x]) end
end)

T.it("socket: energy by tier, kills feed it", function()
  T.eq(P.socket_mj(cfg, 1), cfg.socket.mj.base + cfg.socket.mj.per_tier)
  T.truthy(P.socket_mj(cfg, 10) > P.socket_mj(cfg, 5))
  T.eq(P.kill_joules(cfg, 3000), 3000 * cfg.socket.kill_kj_per_hp * 1000)
end)
