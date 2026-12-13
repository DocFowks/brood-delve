-- Runs the golden vectors inside the game: proves Factorio's Lua produces exactly the values
-- verified by the standalone test suite (determinism between tests and game).
local hash = require("scripts.core.hash")
local tcfg = require("prototypes.config.talents")
local rcfg = require("prototypes.config.rpg")
local Rng = require("scripts.core.rng")
local V = require("scripts.core.selftest_vectors")
local pcfg = require("prototypes.config.population")
local lcfg = require("prototypes.config.loot")
local Population = require("scripts.dungeon.gen.population")
local dcfg = require("prototypes.config.dungeon")
local fx_cfg = require("prototypes.config.fx")
local fx_index = fx_cfg.enabled and require(fx_cfg.index_module) or {}

local relic_cfg = require("prototypes.config.relics")
local rooms_cfg = require("prototypes.config.rooms")
local lair_cfg = require("prototypes.config.lair_affixes")
local LA = require("scripts.dungeon.gen.lair_affixes")
local puzzle_cfg = require("prototypes.config.puzzles")
local boss_cfg = require("prototypes.config.bosses")
local BossFsm = require("scripts.dungeon.bosses.fsm")
local boons_cfg = require("prototypes.config.boons")
local mat_cfg = require("prototypes.config.materials")
local mut_cfg = require("prototypes.config.mutagens")
local heat_cfg = require("prototypes.config.heat")
local codex_cfg = require("prototypes.config.codex")
local adapt_cfg = require("prototypes.config.adaptation")
local inc_cfg = require("prototypes.config.incursions")
local sound_cfg = require("prototypes.config.sounds")
local adorn_cfg = require("prototypes.config.adornments")
local wcfg = require("prototypes.config.weapons")
local selftest = {}

--- @return boolean ok, string report
function selftest.run()
  local failures, checks = {}, 0
  local function check(label, actual, expected)
    checks = checks + 1
    if actual ~= expected then
      failures[#failures + 1] = label .. "=" .. tostring(actual) .. " (expected " .. tostring(expected) .. ")"
    end
  end
  for _, v in ipairs(V.fmix) do check("fmix", hash.fmix(v.input), v.expected) end
  for _, v in ipairs(V.hash_string) do check("string", hash.string(v.input), v.expected) end
  for i, v in ipairs(V.combine) do check("combine#" .. i, hash.combine(table.unpack(v.args)), v.expected) end
  for _, v in ipairs(V.rng_u32) do
    local r = Rng.new(v.seed)
    for i = 1, #v.expected do check("u32 seed " .. v.seed .. "#" .. i, r:u32(), v.expected[i]) end
  end
  for _, v in ipairs(V.rng_dice) do
    local r = Rng.new(v.seed)
    for i = 1, #v.expected do check("dice#" .. i, r:int(v.lo, v.hi), v.expected[i]) end
  end
  if prototypes then
    local function tile(name) checks = checks + 1; if not prototypes.tile[name] then failures[#failures + 1] = "tile " .. name end end
    tile("out-of-map")
    for _, t in pairs(dcfg.themes) do
      for _, n in ipairs(t.floor) do tile(n) end
      tile(t.edge)
    end
    for _, t in pairs(dcfg.themes) do
      for _, r in ipairs(t.rocks) do
        checks = checks + 1
        if not prototypes.entity[r.name] then failures[#failures + 1] = "entity " .. r.name end
      end
      for _, list in ipairs({ t.decor, t.floor_decor }) do
        for _, n in ipairs(list) do
          checks = checks + 1
          if not prototypes.decorative[n] then failures[#failures + 1] = "decorative " .. n end
        end
      end
    end
    for name in pairs(fx_index) do
      checks = checks + 1
      if not helpers.is_valid_animation_path(fx_cfg.prefix .. name) then failures[#failures + 1] = "animation " .. fx_cfg.prefix .. name end
    end
    -- M3 population: rosters, elites, caches, loot items
    local names = { pcfg.caches.entity, pcfg.echo.entity, pcfg.elite.affixes.commander.sticker,
                    pcfg.elite.affixes.molten.flame, pcfg.satchel.overflow_chest }
    for _, roster in pairs(pcfg.rosters) do
      for _, e in ipairs(roster) do
        names[#names + 1] = e.name
        if e.kind == "unit" or e.kind == "worm" then names[#names + 1] = Population.elite_name(e.name) end
        if e.ammo and not prototypes.item[e.ammo.name] then failures[#failures + 1] = "item " .. e.ammo.name end
      end
    end
    for _, n in pairs(pcfg.elite.split_into) do names[#names + 1] = n end
    for _, n in ipairs(names) do
      checks = checks + 1
      if not prototypes.entity[n] then failures[#failures + 1] = "entity " .. n end
    end
    for _, e in ipairs(lcfg.entries) do
      checks = checks + 1
      if not prototypes.item[e.item] then failures[#failures + 1] = "item " .. e.item end
    end
  end
  -- M4 RPG: controls, shortcut, node icons, drones
  if prototypes then
    for _, n in ipairs({ "bd-delver", "bd-mask", "bd-charm", "bd-recall" }) do
      checks = checks + 1
      if not prototypes.custom_input[n] then failures[#failures + 1] = "custom-input " .. n end
    end
    checks = checks + 1
    if not prototypes.shortcut["bd-toggle-delver"] then failures[#failures + 1] = "shortcut bd-toggle-delver" end
    checks = checks + 1
    if not prototypes.entity[rcfg.drones.name] then failures[#failures + 1] = "entity " .. rcfg.drones.name end
    for _, node in ipairs(tcfg.nodes) do
      checks = checks + 1
      if not helpers.is_valid_sprite_path(node.icon) then failures[#failures + 1] = "sprite " .. node.icon end
    end
  end
  -- M5 relics: items, forge, technology, sprites of trees and sets
  if prototypes then
    local function need(kind, name)
      checks = checks + 1
      if not prototypes[kind][name] then failures[#failures + 1] = kind .. " " .. name end
    end
    for _, b in ipairs(relic_cfg.bases) do need("item", b.item) end
    need("item", relic_cfg.dust); need("item", relic_cfg.forge); need("entity", relic_cfg.forge)
    need("recipe", relic_cfg.forge); need("technology", "bd-relic-forging")
    local sprites = {}
    for _, t in ipairs(tcfg.trees) do sprites[#sprites + 1] = "bd-tree-" .. t end
    for _, s in ipairs(relic_cfg.sets) do sprites[#sprites + 1] = "bd-set-" .. s.id end
    for _, sp in ipairs(sprites) do
      checks = checks + 1
      if not helpers.is_valid_sprite_path(sp) then failures[#failures + 1] = "sprite " .. sp end
    end
  end
  -- M6a: lair affix draws match the standalone tests (golden), prototypes used by rooms and affixes
  for _, v in ipairs({ { 12345, "armored,toxic_air,darkness" }, { 777, "corrupted_defenses,armored,toxic_air" },
                       { 4242, "wide_tunnels,bounty,darkness" } }) do
    check("lair affixes " .. v[1], table.concat(LA.roll(lair_cfg, { seed = v[1], tier = 9 }), ","), v[2])
  end
  if prototypes then
    local function need(kind, name)
      checks = checks + 1
      if not prototypes[kind][name] then failures[#failures + 1] = kind .. " " .. name end
    end
    local A = rooms_cfg.archetypes
    for _, n in ipairs({ rooms_cfg.door.entity, A.secret.wall, A.gauntlet.mine, A.gauntlet.vents.flame,
      A.gauntlet.slow.sticker, A.worm_pit.cover.name, A.ichor_well.fluid, A.merchant.entity, lair_cfg.affixes.volatile.explosion }) do
      need("entity", n)
    end
    for _, n in ipairs(A.wreck_vault.wrecks.names) do need("entity", n) end
    for _, n in ipairs(A.ore_vein.ores) do need("entity", n) end
    for _, n in ipairs(lair_cfg.affixes.overgrown.trees) do need("entity", n) end
    for _, n in ipairs(lair_cfg.affixes.acid_floor.splash) do need("entity", n) end
    for _, n in ipairs({ A.acid_lake.deep, A.acid_lake.ford, lair_cfg.affixes.flooded.tile }) do need("tile", n) end
    need("item", rooms_cfg.coins.item)
    for _, o in ipairs(rooms_cfg.market) do need("item", o.item) end
    for _, l in ipairs(A.wreck_vault.wrecks.loot) do need("item", l.item) end
    for _, l in ipairs(rooms_cfg.cache_kinds.ammo) do need("item", l.item) end
    for _, l in ipairs(lair_cfg.affixes.engineers_paradise.parts) do need("item", l.item) end
    local function sprite(sp)
      checks = checks + 1
      if not helpers.is_valid_sprite_path(sp) then failures[#failures + 1] = "sprite " .. sp end
    end
    for id in pairs(rooms_cfg.archetypes) do sprite("bd-room-" .. id) end
    for id in pairs(lair_cfg.affixes) do sprite("bd-lair-affix-" .. id) end
    -- M6b: puzzle and boss prototypes
    need("entity", puzzle_cfg.lock.entity); need("entity", puzzle_cfg.socket.entity)
    need("item", puzzle_cfg.lock.combinator)
    for i = 1, puzzle_cfg.lock.glyphs do need("virtual_signal", ("%s%02d"):format(puzzle_cfg.lock.signal_prefix, i)) end
    need("entity", boss_cfg.pylon.entity); need("entity", boss_cfg.enrage.sticker)
    need("entity", boss_cfg.mechanics.arena_hazard.fire); need("entity", boss_cfg.mechanics.arena_hazard.acid)
    for id, def in pairs(boss_cfg.bosses) do
      need("entity", "bd-boss-" .. id)
      sprite("bd-boss-icon-" .. id)
      for _, k in ipairs({ "sac_entity", "charge_sticker", "pool", "satellite", "pylon_entity", "turret" }) do
        if def.signature[k] then need("entity", def.signature[k]) end
      end
      if def.ammo then need("item", def.ammo) end
    end
    -- M6c: shrine and boon icons
    need("entity", boons_cfg.shrine.entity)
    for _, b in ipairs(boons_cfg.boons) do sprite(b.icon) end
    -- M7: materials, buildings, mutagens, technologies (vanilla packs only, no dead end), vanilla recipes intact
    local function fail(what) failures[#failures + 1] = what end
    local function ok() checks = checks + 1 end
    for key, name in pairs(mat_cfg.items) do if key ~= "ichor" then need("item", name) end end
    for _, e in ipairs({ "bd-chitin-wall-player", "bd-acid-sprayer", "bd-brood-incubator", "bd-ichor-generator",
                          "bd-hive-drill", "bd-pheromone-beacon", "bd-xeno-analyzer", "bd-portable-fab-machine",
                          mat_cfg.outpost.wellhead, mat_cfg.link.entity, "bd-ichor-vent", "bd-hive-ore" }) do
      need("entity", e)
    end
    for _, m in ipairs(mut_cfg.list) do need("item", m.item); need("recipe", m.item) end
    if not prototypes.fluid[mat_cfg.items.ichor] then fail("fluid " .. mat_cfg.items.ichor) end
    ok()
    local vanilla_packs = { ["automation-science-pack"] = true, ["logistic-science-pack"] = true, ["military-science-pack"] = true,
      ["chemical-science-pack"] = true, ["production-science-pack"] = true, ["utility-science-pack"] = true }
    for name, t in pairs(prototypes.technology) do
      if name:sub(1, 3) == "bd-" then
        for pre in pairs(t.prerequisites) do if not prototypes.technology[pre] then fail("tech prereq " .. pre) end end
        for _, ing in ipairs(t.research_unit_ingredients) do
          if not vanilla_packs[ing.name] then fail("tech " .. name .. " pack " .. ing.name) end
        end
        ok()
      end
    end
    local vanilla = { ["iron-gear-wheel"] = { "iron-plate" }, ["plastic-bar"] = { "petroleum-gas", "coal" },
                      ["piercing-rounds-magazine"] = { "firearm-magazine", "steel-plate", "copper-plate" } }
    for name, want in pairs(vanilla) do
      local have = {}
      for _, i in ipairs(prototypes.recipe[name].ingredients) do have[#have + 1] = i.name end
      table.sort(have); table.sort(want)
      if table.concat(have, ",") ~= table.concat(want, ",") then fail("vanilla recipe changed " .. name) end
      ok()
    end
  end
  -- M8: Heat pressures force known affixes, Codex species and Incursion units exist, adaptation variants
  if prototypes then
    for _, pr in ipairs(heat_cfg.pressures) do
      check("pressure affix " .. pr.id, pr.affix == nil or lair_cfg.affixes[pr.affix] ~= nil, true)
    end
    local function need(kind, name) check(kind .. " " .. name, prototypes[kind][name] ~= nil, true) end
    for _, sp in ipairs(codex_cfg.species) do need("entity", sp) end
    for _, r in ipairs(inc_cfg.roster) do need("entity", r.name) end
    -- M9: event sounds are valid paths
    for key, v in pairs(sound_cfg) do
      for sub, p in pairs(type(v) == "table" and v or { [""] = v }) do
        if type(p) == "string" then check("sound " .. key .. sub, helpers.is_valid_sound_path(p), true) end
      end
    end
    for theme in pairs(dcfg.themes) do check("ambient " .. theme, sound_cfg.ambient[theme] ~= nil, true) end
    -- 1.1.0: adornment sprites (every elite affix has a crest, every adaptation type a sigil)
    local function adorn(file) check("adorn " .. file, helpers.is_valid_sprite_path(adorn_cfg.prefix .. file), true) end
    for _, f in ipairs(adorn_cfg.files) do adorn(f) end
    for affix in pairs(pcfg.elite.affixes) do adorn(adorn_cfg.elite.crests[affix] or ("crest-" .. affix)) end
    for _, t in ipairs(adapt_cfg.types) do adorn(adorn_cfg.adapted.prefix .. t) end
    for _, f in pairs(adorn_cfg.boss.crowns) do adorn(f) end
    if settings.startup["bd-enable-adaptation"].value then
      for _, u in ipairs(adapt_cfg.units) do
        for _, t in ipairs(adapt_cfg.types) do
          local v = prototypes.entity["bd-" .. u .. "-adapt-" .. t]
          local pct = v and v.resistances and v.resistances[t] and v.resistances[t].percent or 0
          check("adapt " .. u .. " " .. t, pct >= adapt_cfg.resist / 100 - 1e-6, true)
        end
      end
    end
  end
  -- W1 signature weapons: prototypes, recipes, techs, sounds, vanilla tech scaling
  if prototypes then
    local function need(kind, name)
      checks = checks + 1
      if not prototypes[kind][name] then failures[#failures + 1] = kind .. " " .. name end
    end
    for _, key in ipairs({ "chimera", "arc", "shard", "glaive" }) do
      need("item", wcfg[key].gun); need("item", wcfg[key].ammo)
    end
    for _, c in pairs(wcfg.categories) do need("ammo_category", c) end
    need("entity", wcfg.arc.beam); need("entity", wcfg.glaive.out_projectile); need("entity", wcfg.glaive.back_projectile)
    for _, r in ipairs(wcfg.recipes) do need("recipe", r.name) end
    for _, t in ipairs(wcfg.techs) do need("technology", t.name) end
    for _, s in pairs(wcfg.event_sounds) do
      local path = wcfg.delivered.sounds[s.id] and ("bd-sfx-weapon-" .. s.id) or s.fallback
      if path then check("weapon sound " .. path, helpers.is_valid_sound_path(path), true) end
    end
    for _, rule in ipairs(wcfg.tech_scaling) do
      local t = prototypes.technology[rule.prefix .. "1"]
      if t then
        local found = false
        for _, e in ipairs(t.effects) do if e.ammo_category == rule.cats[1] then found = true end end
        check("weapon tech scaling " .. rule.prefix .. "1", found, true)
      end
    end
  end
  -- M6b: boss draw matches the standalone tests' contract (one boss of the theme, two mechanics)
  local bid, mechs = BossFsm.pick(boss_cfg, "crashed_hulk", 99)
  check("boss pick", bid .. ":" .. #mechs, "corrupted_core:2")
  if #failures > 0 then return false, table.concat(failures, "; ") end
  return true, checks .. " checks"
end

return selftest
