-- Entry point: wiring only. Modules register on the shared dispatcher, bind() is called last.
local Events = require("scripts.core.events")
local Commands = require("scripts.core.commands")
local Storage = require("scripts.core.storage")
local Scheduler = require("scripts.core.scheduler")
local Log = require("scripts.core.log")
local selftest = require("scripts.core.selftest")
local cfg = require("prototypes.config.lairs")
local Registry = require("scripts.lair.registry")
local Placement = require("scripts.lair.placement")
local Lifecycle = require("scripts.lair.lifecycle")
local Interact = require("scripts.lair.interact")
local LairCommands = require("scripts.lair.commands")
local Preview = require("scripts.gui.lair_preview")
local Instance = require("scripts.dungeon.instance")
local DungeonCommands = require("scripts.dungeon.commands")
local PopCommands = require("scripts.dungeon.pop_commands")
local Spawn = require("scripts.dungeon.spawn")
local SatchelGui = require("scripts.gui.satchel")
local pcfg = require("prototypes.config.population")
local rcfg = require("prototypes.config.rpg")
local Rpg = require("scripts.rpg.commands")
local Apply = require("scripts.rpg.apply")
local Progress = require("scripts.rpg.progress")
local Powers = require("scripts.rpg.powers")
local Damage = require("scripts.rpg.damage")
local Notify = require("scripts.rpg.notify")
local Delver = require("scripts.gui.delver")
local Hud = require("scripts.gui.hud")
local RelicCmd = require("scripts.relics.commands")
local Forge = require("scripts.gui.forge")
local Rooms = require("scripts.dungeon.rooms")
local Keyroom = require("scripts.dungeon.keyroom")
local Boss = require("scripts.dungeon.boss")
local Adorn = require("scripts.fx.adorn")
local Shrine = require("scripts.dungeon.shrine")
local Rewards = require("scripts.rewards.runtime")
local Aftermath = require("scripts.rewards.aftermath")
local mcfg = require("prototypes.config.materials")
local Meta = require("scripts.meta.runtime")
local acfg = require("prototypes.config.adaptation")

local MOD_VERSION = script.active_mods[script.mod_name]

local events = Events.new()
local cmds = Commands.new()

local JOB_HANDLERS = {
  lair_backfill = Placement.backfill_job,
}

local function run_selftest()
  local ok, report = selftest.run()
  if ok then
    Log.info("selftest OK (" .. report .. ")")
  else
    Log.error("selftest FAILED: " .. report)
  end
  return ok, report
end

-- Lifecycle -------------------------------------------------------------------------
events:on_init(function()
  Storage.init(storage)
  Spawn.force()
  Rpg.init_all()
  run_selftest()
  Placement.enqueue_backfill()
  Log.info("initialised v" .. MOD_VERSION .. ", storage schema v" .. storage.version)
end)

events:on_configuration_changed(function(data)
  local applied = Storage.migrate(storage)
  if applied > 0 then Log.info("storage migrated to schema v" .. storage.version .. " (" .. applied .. " step(s))") end
  Spawn.force()
  Rpg.init_all()
  if data.mod_changes and data.mod_changes[script.mod_name] then
    run_selftest()
    Placement.enqueue_backfill()
  end
end)

-- World -----------------------------------------------------------------------------
events:on(defines.events.on_chunk_generated, Placement.on_chunk_generated)

events:on(defines.events.on_chunk_charted, function(e)
  local lair = Registry.at_chunk(e.surface_index, e.position.x, e.position.y)
  if lair then Lifecycle.on_charted(lair, e.force) end
end)

events:on(defines.events.on_object_destroyed, function(e)
  local id = storage.lair_by_registration[e.registration_number]
  if not id then return end
  storage.lair_by_registration[e.registration_number] = nil
  local lair = Registry.get(id)
  -- a purged lair (M7) removed its own entrance: nothing else to do
  if lair and lair.state ~= "removed" and lair.state ~= "purged" then Lifecycle.mark_removed(lair) end
end)

events:on_nth_tick(1, function()
  if storage.jobs.head <= storage.jobs.tail then
    Scheduler.run(storage.jobs, JOB_HANDLERS, cfg.placement.scan_chunks_per_tick, Log.error)
  end
  if storage.growth_pass then Lifecycle.step_pass() end
  Instance.tick_generation()
  Instance.tick_transfers()
  Spawn.tick_spawns()
  Notify.flush()
end)

-- Dungeon population ------------------------------------------------------------------------
events:on_nth_tick(pcfg.trigger_period, Spawn.tick_triggers)
events:on_nth_tick(pcfg.elite.affixes.commander.period, Spawn.tick_commanders)
events:on(defines.events.on_object_destroyed, Spawn.on_object_destroyed)
events:on(defines.events.on_entity_damaged, Spawn.on_entity_damaged, Spawn.elite_filters(true))
events:on(defines.events.on_entity_died, Spawn.on_entity_died, Spawn.elite_filters(false))
events:on(defines.events.on_pre_player_died, Instance.on_pre_player_died)

-- Room archetypes and lair affixes (M6a) ------------------------------------------------------
events:on_nth_tick(Rooms.period, Rooms.tick)
events:on_nth_tick(60, Rooms.tick_trapsense)
events:on_nth_tick(60, Rooms.tick_elites)
events:on(defines.events.on_entity_died, Rooms.on_entity_died,
  { { filter = "type", type = "unit" }, { filter = "type", type = "unit-spawner" }, { filter = "type", type = "turret" } })
events:on(defines.events.on_entity_damaged, Rooms.on_entity_damaged, { { filter = "type", type = "unit" } })
events:on(defines.events.on_built_entity, Rooms.on_built)
events:on(defines.events.on_robot_built_entity, Rooms.on_built)
events:on(defines.events.on_pre_player_mined_item, Rooms.on_pre_player_mined_item, { { filter = "type", type = "container" } })

-- Key-room puzzles and bosses (M6b) -----------------------------------------------------------
events:on(defines.events.on_gui_opened, Keyroom.on_gui_opened)
events:on(defines.events.on_gui_click, Keyroom.on_gui_click)
events:on(defines.events.on_gui_closed, Keyroom.on_gui_closed)
events:on(defines.events.on_entity_damaged, Boss.on_entity_damaged, Boss.filters)
events:on(defines.events.on_entity_died, Boss.on_entity_died, Boss.died_filters)
events:on(defines.events.on_player_changed_surface, Boss.on_changed_surface)

-- Shrines and boons (M6c) ---------------------------------------------------------------------
events:on(defines.events.on_gui_opened, Shrine.on_gui_opened)
events:on(defines.events.on_gui_click, Shrine.on_gui_click)
events:on(defines.events.on_gui_closed, Shrine.on_gui_closed)
events:on(defines.events.on_pre_player_died, Shrine.on_pre_player_died)

-- Base-game rewards (M7) --------------------------------------------------------------------------
events:on(defines.events.on_player_used_capsule, Rewards.on_player_used_capsule)
events:on(defines.events.on_player_crafted_item, Rewards.on_player_crafted_item)
events:on(defines.events.on_built_entity, Rewards.on_built)
events:on(defines.events.on_robot_built_entity, Rewards.on_built)
events:on(defines.events.script_raised_built, Rewards.on_built)
events:on(defines.events.on_player_changed_surface, Rewards.on_changed_surface)
events:on_nth_tick(60, Rewards.tick_60)
events:on_nth_tick(mcfg.beacon.poll, Rewards.tick_beacons)
events:on_nth_tick(mcfg.outpost.poll, Aftermath.tick)
events:on(defines.events.on_player_respawned, Instance.on_player_respawned)

-- Meta (M8) -----------------------------------------------------------------------------------------------
events:on(defines.events.on_entity_damaged, Meta.on_entity_damaged, Meta.damaged_filters)
events:on(defines.events.on_player_changed_surface, Meta.on_changed_surface)
events:on_nth_tick(acfg.period, Meta.tick_decay)
events:on_nth_tick(60, Meta.tick_60)

-- Signature weapons (W1, 1.2.0) ----------------------------------------------------------------
local Weapons = require("scripts.combat.weapons")
events:on(defines.events.on_script_trigger_effect, Weapons.on_script_trigger_effect)
events:on(defines.events.on_entity_died, Weapons.on_entity_died, Weapons.died_filters)
events:on_nth_tick(1, Weapons.tick)
events:on_nth_tick(Weapons.cleanup_period, Weapons.tick_cleanup)

-- RPG core (M4) ---------------------------------------------------------------------------
Notify.on(Hud.update)
Notify.on(Delver.refresh)
events:on(defines.events.on_entity_died, Progress.on_entity_died, Progress.filters)
events:on(defines.events.on_entity_damaged, Damage.on_entity_damaged, Damage.filters)
events:on(defines.events.on_object_destroyed, Powers.on_object_destroyed)
events:on(defines.events.on_player_respawned, Rpg.on_player_respawned)
events:on(defines.events.on_player_created, Rpg.on_player_ready)
events:on(defines.events.on_player_joined_game, Rpg.on_player_ready)
events:on(defines.events.on_player_changed_surface, Powers.on_changed_surface)
events:on(defines.events.on_player_changed_surface, Shrine.on_changed_surface)
events:on(defines.events.on_player_driving_changed_state, Powers.on_driving_changed)
events:on(defines.events.on_research_finished, Progress.on_research_finished)
events:on(defines.events.on_rocket_launched, Progress.on_rocket_launched)
events:on(defines.events.on_lua_shortcut, Delver.on_shortcut)
events:on(defines.events.on_gui_click, Rpg.on_gui_click)
events:on(defines.events.on_gui_closed, Delver.on_gui_closed)
events:on("bd-delver", Delver.on_toggle)

-- Relics (M5) ----------------------------------------------------------------------------
events:on(defines.events.on_gui_opened, Forge.on_gui_opened)
events:on(defines.events.on_gui_click, Forge.on_gui_click)
events:on(defines.events.on_player_cursor_stack_changed, Forge.on_inventory_changed)
events:on(defines.events.on_player_main_inventory_changed, Forge.on_inventory_changed)
events:on(defines.events.on_string_translated, RelicCmd.on_string_translated)
events:on("bd-mask", Rpg.on_mask)
events:on("bd-charm", Rpg.on_charm)
events:on("bd-recall", Rpg.on_recall)
events:on_nth_tick(rcfg.condition_period, Apply.tick)
events:on_nth_tick(10, Powers.tick_shields)
events:on_nth_tick(Adorn.turn_period, Adorn.tick_bosses)
events:on_nth_tick(rcfg.abilities.charm.follow_period, Powers.tick_companions)
events:on_nth_tick(rcfg.drones.period, Powers.tick_drones)
events:on_nth_tick(rcfg.hud_period, Hud.tick)

events:on_nth_tick(60, Instance.tick_lifetime)
events:on(defines.events.on_surface_deleted, Instance.on_surface_deleted)

events:on_nth_tick(cfg.growth.check_ticks, function()
  if not storage.growth_pass then Lifecycle.start_pass() end
end)

-- Player ----------------------------------------------------------------------------
events:on("bd-interact", Interact.on_interact)
events:on(defines.events.on_gui_click, Preview.on_gui_click)
events:on(defines.events.on_gui_click, SatchelGui.on_gui_click)
events:on("bd-satchel", SatchelGui.on_toggle)
events:on(defines.events.on_gui_closed, Preview.on_gui_closed)
events:on(defines.events.on_gui_checked_state_changed, Preview.on_gui_checked_state_changed)

-- Commands --------------------------------------------------------------------------
cmds:register("bd-version", function(ctx)
  ctx.reply({ "bd.version", MOD_VERSION, tostring(storage.version) })
end)

cmds:register("bd-state", function(ctx)
  ctx.reply({ "bd.state", tostring(storage.version), tostring(table_size(storage.players)),
              tostring(table_size(storage.lairs)), tostring(table_size(storage.instances)),
              tostring(Scheduler.size(storage.jobs)) })
end, { admin = true })

cmds:register("bd-selftest", function(ctx)
  local ok, report = run_selftest()
  ctx.reply({ ok and "bd.selftest-ok" or "bd.selftest-failed", report })
end)

cmds:register("bd-satchel", function(ctx)
  if ctx.player then SatchelGui.toggle(ctx.player) end
end)

LairCommands.register(cmds)
DungeonCommands.register(cmds)
PopCommands.register(cmds)
require("scripts.dungeon.room_commands").register(cmds)
require("scripts.dungeon.boss_commands").register(cmds)
require("scripts.dungeon.shrine_commands").register(cmds)
require("scripts.rewards.commands").register(cmds)
require("scripts.meta.commands").register(cmds)
require("scripts.combat.commands").register(cmds)
Rpg.register(cmds)
RelicCmd.register(cmds)

remote.add_interface("brood-delve", Rpg.remote())

events:bind(script)
cmds:bind(commands, function() return game end)
