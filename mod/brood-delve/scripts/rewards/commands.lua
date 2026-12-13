-- /bd-dev-m7: base-game rewards, for tools/factorio_rcon.py (admin, JSON replies).
--   kill_boss <inst>          wakes the boss and kills it (boss listeners: cleared lair, hive cores)
--   lair <lair>               state, outpost (entity, products, last tick), link chest
--   claim|purge <lair>        as the player force
--   feed <lair> <item> <n>    puts upkeep items in the wellhead
--   starve <lair>             moves the last production back past the starve time, then runs the upkeep check
--   bonus                     force bonuses and pity
--   schematic <n>             n major-cache schematic rolls for the player force: { got = count }
--   insight <n>               analyzer next to spawn with n xeno data, crafts done by script; research set
--   insight_tick              runs the Insight tick, returns the research progress
--   link <inst>               an Extraction Link in the dungeon, an item put in it: { out = items at the entrance }
--   sprayer                   acid sprayer with Ichor next to a biter: { health before / after }
--   beacon                    pheromone beacon with power in a polluted chunk: { before, after }
--   chitin <inst> <n>         n units killed by the dungeon force: chitin on the ground
--   hive_ore <inst>           hive-ore and ichor-vent entities in the dungeon
--   evo                       enemy evolution on nauvis
local Instance = require("scripts.dungeon.instance")
local Registry = require("scripts.lair.registry")
local Aftermath = require("scripts.rewards.aftermath")
local Rewards = require("scripts.rewards.runtime")
local Boss = require("scripts.dungeon.boss")
local Rooms = require("scripts.dungeon.rooms")
local Materialize = require("scripts.dungeon.materialize")
local mcfg = require("prototypes.config.materials")

local M7 = {}

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function spot(surface, name, pos, radius)
  return surface.find_non_colliding_position(name, pos, radius or 20, 0.5)
end

function M7.register(cmds)
  cmds:register("bd-dev-m7", function(ctx)
    local a = args(ctx.parameter)
    local sub = a[1]
    local reply = function(t) ctx.reply(helpers.table_to_json(t)) end
    local force = game.forces.player
    local nauvis = game.surfaces.nauvis
    if sub == "kill_boss" then
      local inst = Instance.get(tonumber(a[2] or ""))
      local b = inst and inst.boss
      if not b then reply({ ok = false, why = "no boss" }); return end
      if b.state == "waiting" then Boss.wake(inst) end
      local e = b.entity
      if not (e and e.valid) then reply({ ok = false, why = "no boss entity" }); return end
      e.die(force)
      local lair = Registry.get(inst.lair_id)
      reply({ ok = true, state = b.state, lair_state = lair.state })
    elseif sub == "lair" then
      local lair = Registry.get(tonumber(a[2] or ""))
      if not lair then reply({ ok = false }); return end
      local o = lair.outpost
      local out = { ok = true, state = lair.state, entrance = lair.entity and lair.entity.valid or false }
      if o then
        out.outpost = { valid = o.entity and o.entity.valid or false, last_tick = o.last_tick, last_done = o.last_done,
          done = o.entity and o.entity.valid and o.entity.products_finished or -1,
          ichor = o.entity and o.entity.valid and o.entity.get_fluid_count(mcfg.items.ichor) or 0 }
      end
      if lair.link_out and lair.link_out.valid then
        out.link = {}
        for _, it in ipairs(lair.link_out.get_inventory(defines.inventory.linked_container_main).get_contents()) do
          out.link[it.name] = it.count
        end
      end
      reply(out)
    elseif sub == "claim" or sub == "purge" then
      local lair = Registry.get(tonumber(a[2] or ""))
      if not lair then reply({ ok = false }); return end
      if sub == "claim" then reply({ ok = Aftermath.claim(force, "dev", lair) })
      else
        local ok, r = Aftermath.purge(force, "dev", lair)
        reply({ ok = ok, nests = r and r.nests, evo = r and r.evo, bonus = r and r.bonus, items = r and #r.items })
      end
    elseif sub == "feed" then
      local lair = Registry.get(tonumber(a[2] or ""))
      local e = lair and lair.outpost and lair.outpost.entity
      if not (e and e.valid) then reply({ ok = false }); return end
      reply({ ok = true, inserted = e.insert({ name = a[3], count = tonumber(a[4] or "1") }) })
    elseif sub == "starve" then
      local lair = Registry.get(tonumber(a[2] or ""))
      local o = lair and lair.outpost
      if not o then reply({ ok = false }); return end
      o.last_tick = game.tick - settings.global["bd-outpost-starve-minutes"].value * 3600 - 1
      if o.entity and o.entity.valid then o.last_done = o.entity.products_finished end
      Aftermath.tick()
      reply({ ok = true, state = lair.state })
    elseif sub == "bonus" then
      local s = storage.aftermath
      reply({ ok = true, bonus = s.bonus, pity = s.pity, mining = force.mining_drill_productivity_bonus,
        lab = force.laboratory_speed_modifier, health = force.character_health_bonus })
    elseif sub == "schematic" then
      local got = 0
      for i = 1, tonumber(a[2] or "1") do if Aftermath.schematic(force, 1000 + i) then got = got + 1 end end
      reply({ ok = true, got = got, pity = storage.aftermath.pity[force.name] })
    elseif sub == "insight" then
      local pos = spot(nauvis, mcfg.insight.analyzer, { 20, 20 })
      local e = nauvis.create_entity({ name = mcfg.insight.analyzer, position = pos, force = force, raise_built = true })
      local out = e.get_inventory(defines.inventory.crafter_output)
      out.insert({ name = mcfg.items.spark, count = tonumber(a[2] or "10") })
      -- techs with a research trigger (crafting...) are done first, then a lab tech whose prerequisites are met
      for name, t in pairs(force.technologies) do
        if t.prototype.research_trigger then t.researched = true end
      end
      local pick
      for name, t in pairs(force.technologies) do
        if not pick and t.enabled and not t.researched and not t.prototype.research_trigger then
          local ready = true
          for _, pre in pairs(t.prerequisites) do if not pre.researched then ready = false end end
          if ready then pick = name end
        end
      end
      if pick then force.add_research(pick) end
      reply({ ok = e ~= nil, research = force.current_research and force.current_research.name,
        units = force.current_research and force.current_research.research_unit_count, progress = force.research_progress })
    elseif sub == "insight_tick" then
      Rewards.tick_60()
      local left = 0
      for _, e in pairs(storage.rewards.analyzers) do
        if e.valid then left = left + e.get_inventory(defines.inventory.crafter_output).get_item_count(mcfg.items.spark) end
      end
      reply({ ok = true, progress = force.research_progress, sparks_left = left })
    elseif sub == "link" then
      local inst = Instance.get(tonumber(a[2] or ""))
      if not inst then reply({ ok = false }); return end
      local surface = game.get_surface(inst.surface_index)
      local c = Materialize.world(inst, Rooms.room_center(inst, inst.layout.rooms[1]))
      local e = surface.create_entity({ name = mcfg.link.entity, position = spot(surface, mcfg.link.entity, c), force = force })
      local linked = Rewards.link(e, nil)
      local n = e.insert({ name = "iron-plate", count = 37 })
      reply({ ok = linked, inserted = n, link_id = e.link_id, lair = inst.lair_id })
    elseif sub == "sprayer" then
      -- four sprayers aimed at idle biters 15 tiles away (turret wake-up and aim vary: one hit is enough)
      storage.dev = storage.dev or {}
      storage.dev.sprayer = {}
      for k = 0, 3 do
        local pos = spot(nauvis, "bd-acid-sprayer", { -40, -200 + k * 30 })
        local t = nauvis.create_entity({ name = "bd-acid-sprayer", position = pos, force = force })
        t.insert_fluid({ name = mcfg.items.ichor, amount = 100 })
        local biter = nauvis.create_entity({ name = "medium-biter", position = spot(nauvis, "medium-biter", { pos.x + 15, pos.y }),
          force = "enemy" })
        t.shooting_target = biter
        table.insert(storage.dev.sprayer, { t = t, biter = biter, hp = biter.health })
      end
      reply({ ok = #storage.dev.sprayer == 4 })
    elseif sub == "sprayer_check" then
      local d = storage.dev and storage.dev.sprayer
      if not d then reply({ ok = false }); return end
      local hit = 0
      for _, p in ipairs(d) do if not p.biter.valid or p.biter.health < p.hp then hit = hit + 1 end end
      reply({ ok = true, hit = hit, flames = nauvis.count_entities_filtered({ name = "bd-acid-flame" }) })
    elseif sub == "beacon" then
      local pos = spot(nauvis, "bd-pheromone-beacon", { 200, 200 })
      local e = nauvis.create_entity({ name = "bd-pheromone-beacon", position = pos, force = force, raise_built = true })
      local eei = nauvis.create_entity({ name = "electric-energy-interface", position = spot(nauvis, "electric-energy-interface", { pos.x + 4, pos.y }),
        force = force })
      local pole = nauvis.create_entity({ name = "medium-electric-pole", position = spot(nauvis, "medium-electric-pole", { pos.x + 2, pos.y + 2 }),
        force = force })
      eei.electric_buffer_size = 1e9
      eei.power_production = 1e6
      nauvis.pollute(pos, 500)
      storage.dev = storage.dev or {}
      storage.dev.beacon = { e = e, pos = pos }
      reply({ ok = e ~= nil and eei ~= nil and pole ~= nil, before = nauvis.get_pollution(pos) })
    elseif sub == "beacon_check" then
      local d = storage.dev and storage.dev.beacon
      if not d then reply({ ok = false }); return end
      reply({ ok = true, after = nauvis.get_pollution(d.pos), status = d.e.valid and d.e.status or -1 })
    elseif sub == "chitin" then
      local inst = Instance.get(tonumber(a[2] or ""))
      if not inst then reply({ ok = false }); return end
      local surface = game.get_surface(inst.surface_index)
      local before = surface.count_entities_filtered({ name = "item-on-ground" })
      local killed = 0
      for _, u in ipairs(surface.find_entities_filtered({ type = "unit", force = "bd-brood", limit = tonumber(a[3] or "20") })) do
        if u.valid then u.die(force); killed = killed + 1 end
      end
      local chitin = 0
      for _, g in ipairs(surface.find_entities_filtered({ name = "item-on-ground" })) do
        if g.stack.valid_for_read and g.stack.name == mcfg.items.chitin then chitin = chitin + g.stack.count end
      end
      reply({ ok = true, killed = killed, chitin = chitin, ground_before = before })
    elseif sub == "hive_ore" then
      local inst = Instance.get(tonumber(a[2] or ""))
      if not inst then reply({ ok = false }); return end
      local surface = game.get_surface(inst.surface_index)
      reply({ ok = true, hive_ore = surface.count_entities_filtered({ name = mcfg.items.hive_ore }),
        vents = surface.count_entities_filtered({ name = "bd-ichor-vent" }),
        crude = surface.count_entities_filtered({ name = "crude-oil" }) })
    elseif sub == "evo" then
      reply({ ok = true, evo = game.forces.enemy.get_evolution_factor(nauvis) })
    else
      reply({ ok = false, why = "unknown subcommand" })
    end
  end)
end

return M7
