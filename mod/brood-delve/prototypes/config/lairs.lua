-- Overworld lair tuning (M1). Pure data, shared by data stage, control stage and tests.
-- Player-facing knobs live in mod settings (prototypes/config/settings.lua); these are design constants.
return {
  surfaces = { "nauvis" },

  placement = {
    region_margin_chunks = 1,      -- candidate chunk kept this far from the region border (spacing guarantee)
    density_ramp_tiles = 300,      -- density rises linearly from min distance over this many tiles
    jitter_min = 6, jitter_max = 26, -- tile offset of the entrance inside its chunk
    place_search_radius = 6,       -- find_non_colliding_position radius
    place_search_precision = 1,
    alternative_spots = 3,         -- extra hashed spots in the same jitter window before clearing
    clear_radius = 4,              -- trees/rocks removed around the desired spot as a last resort
    player_structure_clearance = 48, -- no lair this close to a player-force entity (existing saves)
    theme_sample_radius = 7,       -- square half-size used to count tiles for the theme
    scan_chunks_per_tick = 8,      -- backfill of already generated chunks
  },

  tier = { k_evo = 4 },            -- tier bonus = floor(evolution * k_evo)

  growth = {
    check_ticks = 3600,            -- one pollution sample per active lair per period
    lairs_per_tick = 10,           -- round-robin batch size
    absorb_factor = 1.0,
    growth_base = 3000,            -- threshold(tier) = growth_base * tier ^ growth_exp
    growth_exp = 1.2,
    raging_tier_gain = 2,
    raging_total = 40000,
  },

  guards = {
    budget_base = 4, budget_per_tier = 3, max_count = 12,
    ring_min = 10, ring_max = 18,
    roster = {
      { name = "small-worm-turret", cost = 1, min_tier = 1, max_tier = 4 },
      { name = "medium-worm-turret", cost = 2, min_tier = 3, max_tier = 7 },
      { name = "big-worm-turret", cost = 4, min_tier = 6, max_tier = 20 },
      { name = "behemoth-worm-turret", cost = 6, min_tier = 9, max_tier = 20 },
      { name = "biter-spawner", cost = 4, min_tier = 2, max_tier = 20 },
      { name = "spitter-spawner", cost = 4, min_tier = 3, max_tier = 20 },
    },
  },

  entrance = {
    scale = 1.5,
    light_size = 18,
    light_intensity = { dormant = 0, awake = 0.5, swelling = 0.75, raging = 1.0, cleared = 0.15 },
    chart_tag_icon = { type = "entity", name = "biter-spawner" }, -- used while theme_signals = false
    -- Custom art switches (docs/prompts/assets-nano-banana/2026-12-12-M1.md). Turn on only once the
    -- files exist and tools/assets validation passes; otherwise vanilla graphics are used.
    custom_sprite = true,         -- graphics/entity/lair-entrance/<theme>{,-shadow,-glow}.png + .lua
    custom_sprite_tiles = 5,
    theme_signals = true,         -- graphics/icons/signal/theme-<theme-with-dashes>.png
  },

  themes = {
    order = { "fungal_warren", "acid_wastes", "chitin_depths", "crashed_hulk", "ember_rift", "flooded_burrows" },
    flood_threshold = 0.2,         -- water fraction forcing flooded_burrows
    flood_theme = "flooded_burrows",
    tile_groups = {
      grass = { "grass-1", "grass-2", "grass-3", "grass-4" },
      sand = { "sand-1", "sand-2", "sand-3" },
      desert = { "red-desert-0", "red-desert-1", "red-desert-2", "red-desert-3" },
      dirt = { "dirt-1", "dirt-2", "dirt-3", "dirt-4", "dirt-5", "dirt-6", "dirt-7", "dry-dirt" },
      water = { "water", "deepwater", "water-green", "deepwater-green", "water-shallow", "water-mud" },
    },
    defs = {
      fungal_warren = { base_weight = 1, min_tier = 1, affinity = { grass = 8 },
                        spawner = "spitter-spawner", tint = { 0.35, 0.8, 0.3, 1 }, light = { 0.4, 1, 0.3 } },
      acid_wastes = { base_weight = 1, min_tier = 1, affinity = { sand = 8, desert = 2 },
                      spawner = "spitter-spawner", tint = { 0.85, 0.9, 0.25, 1 }, light = { 0.85, 1, 0.2 } },
      chitin_depths = { base_weight = 1, min_tier = 1, affinity = { dirt = 8 },
                        spawner = "biter-spawner", tint = { 0.5, 0.3, 0.7, 1 }, light = { 0.6, 0.35, 1 } },
      crashed_hulk = { base_weight = 0.6, min_tier = 1, affinity = {},
                       spawner = "biter-spawner", tint = { 0.8, 0.2, 0.2, 1 }, light = { 1, 0.25, 0.2 } },
      ember_rift = { base_weight = 0.5, min_tier = 5, affinity = { desert = 8 },
                     spawner = "biter-spawner", tint = { 1, 0.45, 0.1, 1 }, light = { 1, 0.5, 0.1 } },
      flooded_burrows = { base_weight = 0.3, min_tier = 1, affinity = { water = 6 },
                          spawner = "spitter-spawner", tint = { 0.25, 0.5, 0.95, 1 }, light = { 0.3, 0.6, 1 } },
    },
  },
}
