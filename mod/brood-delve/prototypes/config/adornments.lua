-- Monster adornments (1.1.0, pure data): sprites drawn by script on dungeon creatures (they follow the unit
-- and vanish with it). Files graphics/entity/adornments/<file>.png, 128 px; sprite prototype "bd-adorn-<file>",
-- 2 tiles wide at scale 1. Sizes are in tiles, offsets from the unit position.
return {
  dir = "__brood-delve__/graphics/entity/adornments/",
  prefix = "bd-adorn-",
  files = { "elite-ring", "crest-shielded", "crest-vampiric", "crest-splitter", "crest-molten", "crest-commander",
            "crest-blink", "crest-hoarder", "sigil-physical", "sigil-explosion", "sigil-fire", "sigil-acid", "sigil-laser",
            "sigil-electric", "sigil-poison", "boss-arena-sigil", "crown-behemoth-alpha", "crown-acid-queen",
            "crown-worm-tyrant" },
  sprite_tiles = 2,                       -- size of a sprite at scale 1

  -- elite: a ring under the feet (tinted with the affix color) and the affix crest above the head
  elite = {
    ring = { file = "elite-ring", size = 1.6, layer = "lower-object-above-shadow", alpha = 0.85 },  -- size x selection width
    crest = { size = 0.9, above = 0.35, layer = "air-object" },        -- tiles; above = tiles over the selection box top
    crests = { shielded = "crest-shielded", vampiric = "crest-vampiric", splitter = "crest-splitter",
               molten = "crest-molten", commander = "crest-commander", blink = "crest-blink", hoarder = "crest-hoarder" },
    tinted = { splitter = true },         -- crests drawn white, colored by the affix color
  },
  -- hive-adapted unit: the sigil of the damage type it resists, above the head
  adapted = { prefix = "sigil-", size = 0.7, above = 0.3, layer = "air-object" },
  -- boss: an arena sigil under it (turning slowly) and, for some bosses, a crown above the head
  boss = {
    sigil = { file = "boss-arena-sigil", size = 1.5, layer = "lower-object-above-shadow", alpha = 0.8,
              turn_period = 10, turn_step = 0.004 },              -- orientation += step every period (ticks)
    crown = { size = 1.6, above = 0.2, layer = "air-object" },
    crowns = { behemoth_alpha = "crown-behemoth-alpha", acid_queen = "crown-acid-queen", worm_tyrant = "crown-worm-tyrant" },
    sigil_for = { behemoth_alpha = true, acid_queen = true, worm_tyrant = true },
  },
}
