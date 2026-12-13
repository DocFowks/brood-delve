-- Dungeon generation and instance balance (pure data, shared by data stage, control stage and tests).
-- Distances are in tiles, a cell = one chunk (32x32 tiles).
return {
  cell = 32,
  grid_max = 12,                 -- the layout fits in grid_max x grid_max cells

  path = { base = 4, per_tier = 0.8, jitter = 1 },            -- critical path length L = base + floor(tier*per_tier) +/- jitter
  branches = { base = 1, per_tiers = 3, depth_max = 2 },      -- count = base + floor(tier/per_tiers)
  loops = { per_tiers = 4, min_from_tier = 3 },               -- k = floor(tier/per_tiers), at least 1 from min_from_tier
  boss_big = true,                                            -- 2x2 cells boss chamber when there is room
  attempts = 5,                                               -- layout attempts before the fallback layout

  -- Shape weights per role. Shapes: rect, ellipse, cave.
  shapes = {
    antechamber = { rect = 1 },
    boss = { ellipse = 2, cave = 1 },
    treasure = { rect = 1, ellipse = 1, cave = 1 },
    key = { rect = 1, ellipse = 1, cave = 1 },
    generic = { rect = 2, ellipse = 1, cave = 2 },
    big = { ellipse = 2, rect = 1 },  -- 2x2 rooms: convex shapes only (a 64x64 cave costs too much per tick)
  },
  room = {
    margin_min = 3, margin_max = 6,   -- free tiles between the shape and its cells' border (corridors cross it)
    min_size = 12,                    -- smallest side of a rect / diameter of an ellipse
    antechamber_min = 16,
  },
  cave = { fill = 0.45, wall_birth = 5, wall_survive = 4, iterations = 4 },
  corridor = { width_min = 3, width_max = 5, door_jitter = 4 },
  band = { width = 3 },               -- walkable "edge" tiles around the floor, where rocks stand
  -- Cave walls: indestructible, non-minable vanilla rocks. "wall" lines the outer ring of the band
  -- (hides the straight edge of the void), "inner" scatters a few closer to the floor. Rings count from
  -- the floor (1 = touching it). Rock names come from the theme.
  rocks = {
    wall = { ring = 3, chance = 0.85, stride = 2 },
    inner = { ring = 2, chance = 0.06, stride = 5 },
    border_keepout = 1,
  },
  validate = { min_tiles = 900, max_tiles = 90000 },
  portal_offset = { 0, -5 },          -- from the antechamber center
  spawn_offset = { 0, 3 },

  -- Instance surface.
  surface = { margin_chunks = 1, request_ahead = 4 },
  gen_units_per_tick = 1.5,             -- generation cost budget per tick (1 unit ~ 0.25 ms; see COST in gen/generate.lua)

  -- Themes: floor tiles (organic blobs from low to high noise, a name may repeat to weigh it; prefer
  -- tiles with vanilla transitions: lab and shallow-water tiles keep hard 2x2 steps), edge tile (band), lighting
  -- (daytime 0 = noon, 0.5 = midnight), wall rocks, decoratives (band: dense, floor: sparse).
  themes = {
    fungal_warren = { floor = { "grass-3", "grass-4", "dirt-5", "dirt-6" }, edge = "dirt-6",
                      daytime = 0.33, min_brightness = 0.5, solar = 0.2,
                      rocks = { { name = "huge-rock", weight = 1 }, { name = "big-rock", weight = 2 } },
                      decor = { "dark-mud-decal", "brown-fluff", "green-carpet-grass", "small-rock", "tiny-rock", "medium-rock" },
                      floor_decor = { "green-asterisk-mini", "brown-fluff", "tiny-rock" } },
    acid_wastes = { floor = { "sand-2", "sand-3", "red-desert-1" }, edge = "red-desert-1",
                    daytime = 0.3, min_brightness = 0.55, solar = 0.5,
                    rocks = { { name = "big-sand-rock", weight = 2 }, { name = "huge-rock", weight = 1 } },
                    decor = { "sand-decal", "sand-dune-decal", "small-sand-rock", "medium-sand-rock", "tiny-rock" },
                    floor_decor = { "sand-decal", "small-sand-rock" } },
    chitin_depths = { floor = { "dirt-7", "nuclear-ground", "dirt-4", "nuclear-ground" }, edge = "dirt-7",
                      daytime = 0.35, min_brightness = 0.5, solar = 0,
                      rocks = { { name = "huge-rock", weight = 2 }, { name = "big-rock", weight = 1 } },
                      decor = { "nuclear-ground-patch", "worms-decal", "enemy-decal", "small-rock", "tiny-rock" },
                      floor_decor = { "worms-decal", "tiny-rock" } },
    crashed_hulk = { floor = { "refined-concrete", "concrete", "concrete", "stone-path" }, edge = "stone-path",
                     daytime = 0.33, min_brightness = 0.5, solar = 0.3,
                     rocks = { { name = "huge-rock", weight = 1 }, { name = "big-rock", weight = 2 } },
                     decor = { "cracked-mud-decal", "light-mud-decal", "small-rock", "tiny-rock", "medium-rock" },
                     floor_decor = { "cracked-mud-decal", "tiny-rock" } },
    ember_rift = { floor = { "red-desert-0", "red-desert-2", "red-desert-3", "dirt-7" }, edge = "dirt-7",
                   daytime = 0.32, min_brightness = 0.5, solar = 0.4,
                   rocks = { { name = "big-sand-rock", weight = 2 }, { name = "huge-rock", weight = 1 } },
                   decor = { "red-desert-decal", "red-asterisk", "small-sand-rock", "medium-sand-rock", "tiny-rock" },
                   floor_decor = { "red-desert-decal", "red-asterisk" } },
    flooded_burrows = { floor = { "grass-1", "dirt-2", "dirt-4", "dirt-2", "water-mud" }, edge = "dirt-4", water = true,
                        daytime = 0.33, min_brightness = 0.5, solar = 0.3,
                        rocks = { { name = "huge-rock", weight = 2 }, { name = "big-rock", weight = 1 } },
                        decor = { "dark-mud-decal", "muddy-stump", "green-carpet-grass", "small-rock", "tiny-rock" },
                        floor_decor = { "green-carpet-grass", "dark-mud-decal" } },
  },
  floor_noise = 10,
  floor_clear_radius = 7,             -- around portal and spawn, the theme's last floor tile (water) is not used                   -- size (tiles) of the floor value-noise lattice (organic blobs, no squares)
  decor = { band_chance = 0.35, floor_chance = 0.025, amount_max = 3 },

  portal = { custom_sprite = true, scale = 0.5, animation_speed = 0.25 },
}
