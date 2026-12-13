-- Key-room puzzles (M6b, pure data). The key room of the critical path holds a hive lock (circuit code)
-- or a power socket (energy); solving it opens the hive door on the lock corridor.
return {
  lock = {
    entity = "bd-hive-lock",
    glyphs = 12,                      -- virtual signals bd-glyph-01 .. bd-glyph-12
    signal_prefix = "bd-glyph-",
    -- signals in a code by tier; T>=sequence_tier asks for two codes in a row
    signals = { { min_tier = 1, n = 1 }, { min_tier = 4, n = 2 }, { min_tier = 7, n = 3 } },
    value = { min = 1, base = 4, per_tier = 0.5, max = 9 },
    sequence_tier = 8,
    poll = 30,                        -- ticks between two reads of the lock's circuit networks
    ambush = { budget = 0.5, radius = 10 }, -- a wrong dial entry: units for budget x room budget
    combinator = "constant-combinator", -- always in the key room's cache
    glyph = { scale = 0.9, spacing = 1.6, margin = 4 },
    decipher = { 1, 2, 99 },          -- Decipher rank -> signals revealed
  },
  socket = {
    entity = "bd-power-socket",
    mj = { base = 20, per_tier = 12 }, -- energy to store (MJ)
    kill_kj_per_hp = 4,               -- every enemy killed in the room adds k x max health (kJ)
    poll = 30,
    bar = { width = 3, color = { 0.4, 0.8, 1 }, back = { 0.1, 0.1, 0.1, 0.7 } },
  },
  key_archetypes = { "lock_chamber", "power_gate" },
  door_inset = 1,
}
