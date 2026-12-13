-- Ordered storage migrations. migrations[n] upgrades a table from version n-1 to n.
-- Rules: append only, never edit a released migration, each one idempotent.
return {
  -- v1: initial schema (M0).
  function(st)
    st.players = st.players or {}     -- [player_index] = profile (M4)
    st.lairs = st.lairs or {}         -- [lair_id] = lair record (M1)
    st.lair_by_region = st.lair_by_region or {}
    st.instances = st.instances or {} -- [surface_index] = dungeon instance (M2)
    st.jobs = st.jobs or {}           -- scheduler queue (M2)
    st.hive = st.hive or { adaptation = {} }
    st.next_id = st.next_id or { lair = 1, instance = 1 }
    st.debug = st.debug or false
  end,

  -- v2: overworld lairs (M1).
  function(st)
    st.lair_chunk_index = st.lair_chunk_index or {}   -- ["si:cx:cy"] = lair_id (chunk holding the entrance)
    st.lair_by_registration = st.lair_by_registration or {} -- [on_object_destroyed registration] = lair_id
    st.lair_rejections = st.lair_rejections or {}     -- [reason] = count (diagnostics)
    if type(st.jobs) ~= "table" or st.jobs.head == nil then st.jobs = { head = 1, tail = 0, items = {} } end
    st.growth_pass = st.growth_pass or nil            -- { ids = {...}, i = 1 } while a pass runs
  end,

  -- v3: dungeon instances (M2). instances are now keyed by instance id (the v1 table was never used).
  function(st)
    st.instances = st.instances or {}                 -- [instance_id] = instance record
    st.instance_by_surface = st.instance_by_surface or {} -- [surface_index] = instance id
    st.instance_stats = st.instance_stats or { created = 0, deleted = 0 }
    for _, lair in pairs(st.lairs) do lair.run_count = lair.run_count or 0 end
    st.next_id.instance = st.next_id.instance or 1
  end,

  -- v4: teleports delayed to the middle of the teleport effect (0.3.2).
  function(st)
    st.transfers = st.transfers or {} -- [player_index] = { at, kind = "in"|"out", from, surface_index, x, y, inst }
  end,

  -- v5: dungeon population, elites, caches, satchels, echo caches (M3).
  function(st)
    st.echo_caches = st.echo_caches or {} -- [lair_id] = { [player_index] = echo cache record }
    st.pop_regs = st.pop_regs or {}       -- [on_object_destroyed registration] = { inst, room }
    st.elites = st.elites or {}           -- [unit_number] = { inst, affix, shield?, label }
  end,

  -- v6: RPG core (M4): level, xp, talents, abilities on every profile; companions.
  function(st)
    for _, p in pairs(st.players) do
      p.level = p.level or 1
      p.xp = p.xp or 0
      p.talents = p.talents or {}
      p.abilities = p.abilities or {}
      p.companions = p.companions or {}
    end
    st.thralls = st.thralls or {} -- [unit_number] = { owner = player_index, entity }
    st.gui_dirty = st.gui_dirty or {} -- [player_index] = true: GUI to refresh next tick
  end,

  -- v7: relics (M5). Equipped relics live in a script inventory created on demand (players[i].relics).
  function(st)
    st.relic_drops = st.relic_drops or {} -- [player_index] = relics found (statistics, future pity timer)
  end,

  -- v8: dungeon content (M6a). Instances carry archetypes, lair affixes and features themselves.
  function(st)
    st.dev = st.dev or {}             -- debug overrides: archetypes = { role = id }, affixes = { ids }
    st.echoed = st.echoed or {}       -- [unit_number] = true: an echoing unit that already came back once
    st.trapsense = st.trapsense or {} -- [player_index] = { render ids }
    st.wrecks = st.wrecks or {}       -- [unit_number] = { inst, loot }: wreck vault salvage
  end,

  -- v9: key-room puzzles and bosses (M6b). inst.puzzle / inst.boss live on new instances.
  function(st)
    st.boss_units = st.boss_units or {} -- [unit_number] = instance id of a living boss
    st.boss_kills = st.boss_kills or {} -- [boss id] = kills (Codex, M8)
  end,

  -- v10: shrine boons (M6c). players[i].boons = { [instance id] = { boon ids } }, lost on exit / death.
  function(st)
    for _, p in pairs(st.players or {}) do p.boons = p.boons or {} end
  end,

  -- v11: base-game rewards (M7). aftermath = claim / purge / force bonuses / schematic pity;
  -- rewards = analyzers, beacons, Insight windows, Extraction Links, portable fabs.
  function(st)
    st.aftermath = st.aftermath or { evo_log = {}, bonus = {}, pity = {} }
    st.rewards = st.rewards or { analyzers = {}, beacons = {}, insight = {}, links = {}, fabs = {} }
  end,

  -- v12: meta (M8). hall = { [lair id] = { heat, tick, names } }; incursions = { next_tick, queue, count };
  -- hive.adaptation = { [damage type] = damage }; players[i].codex and .pressures are created on use.
  function(st)
    st.hall = st.hall or {}
    st.incursions = st.incursions or {}
    st.hive = st.hive or {}
    st.hive.adaptation = st.hive.adaptation or {}
  end,

  -- v13: dungeon ambience (1.0.1). ambient = { [player index] = { surface, next_tick } }.
  function(st)
    st.ambient = st.ambient or {}
  end,

  -- v14: signature weapons (1.2.0). weapons = { chimera, shards, shatter_queue, arcs, next_arc, glaives, next_glaive, stats }
  -- (scripts/combat/weapons.lua).
  function(st)
    st.weapons = st.weapons or { chimera = {}, shards = {}, shatter_queue = {}, arcs = {}, next_arc = 0,
                                 glaives = {}, next_glaive = 0, stats = {} }
  end,
}
