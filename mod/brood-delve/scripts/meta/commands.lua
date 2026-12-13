-- /bd-dev-m8: meta systems, for tools/factorio_rcon.py (admin, JSON replies).
--   create <lair> <pressures|none> [party_n]  new instance with Heat pressures (comma list) and party size
--   inst <inst>                     heat, affixes, multipliers, adaptation of an instance
--   plan <inst>                     planned threat budget, elites and archetypes (once generated)
--   pressures <ids|none>            the first player's chosen pressures
--   adapt_set <type> <amount>       hive adaptation tally (adapt_set none 0 clears it)
--   adapt                           the tally and the type picked now
--   units <inst>                    unit names on the instance surface
--   activate <inst>                 activates every room (spawns)
--   codex [player]                  the player's Codex
--   credit <species> <n> [player]   adds Codex kills
--   hit <unit> <amount> <type>      a unit on nauvis takes damage from the first player's character: { lost }
--   hall                            Hall of Delves (top 20)
--   incursion <lair>                raging lair, a gun turret 80 tiles away, one Incursion: { members, target }
--   incursion_tick <on|off>         setting on/off, next tick now, two tick_60 passes: { count }
--   speaker <lair>                  first player next to the lair entrance, tick: { destructible }
--   satchel                         the first player's satchel size
--   boss_xp <inst>                  xp the boss would give now (0 without a live boss), and the instance xp_mult
--   party_place <lair>              every connected player next to the lair entrance (invulnerable, cease-fire)
--   exit_all                        every connected player out of their dungeon
--   kill <inst> <n>                 n hive units of the instance die, killed by the players in turn: { killed }
--   players                         connected players: names, surfaces, instance ids
--   heat_click <pressure>           ticks the pressure's checkbox in the open lair preview (as a click would)
--   heat_label                      the open preview's heat line
--   delver <tab> <element>          opens the Delver window on a tab: { cells } of the named table (close: tab 0)
local Instance = require("scripts.dungeon.instance")
local Registry = require("scripts.lair.registry")
local Spawn = require("scripts.dungeon.spawn")
local Boss = require("scripts.dungeon.boss")
local Meta = require("scripts.meta.runtime")
local Codex = require("scripts.meta.codex")
local Adapt = require("scripts.meta.adapt")
local ccfg = require("prototypes.config.codex")
local acfg = require("prototypes.config.adaptation")
local Satchel = require("scripts.dungeon.satchel")
local Preview = require("scripts.gui.lair_preview")
local Delver = require("scripts.gui.delver")

local function find(e, name)
  if e.name == name then return e end
  for _, c in ipairs(e.children) do
    local r = find(c, name)
    if r then return r end
  end
end

local M8 = {}

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function list(s)
  local out = {}
  if s and s ~= "none" then for id in string.gmatch(s, "[^,]+") do out[#out + 1] = id end end
  return out
end

local function inst_info(inst)
  return { ok = true, id = inst.id, heat = inst.heat, pressures = inst.pressures, affixes = inst.affixes,
    reward_mult = inst.reward_mult, xp_mult = inst.xp_mult, ilvl_bonus = inst.ilvl_bonus, party_n = inst.party_n,
    budget_mult = inst.budget_mult, elite_mult = inst.elite_mult, satchel_mult = inst.satchel_mult,
    no_shrine = inst.exclude and inst.exclude.shrine or false, boss_enraged = inst.boss_enraged or false,
    adapt = inst.adapt or "none", state = inst.state }
end

function M8.register(cmds)
  cmds:register("bd-dev-m8", function(ctx)
    local a = args(ctx.parameter)
    local sub = a[1]
    local reply = function(t) ctx.reply(helpers.table_to_json(t)) end
    local player = game.players[tonumber(a[4] or "") or 1]
    if sub == "create" then
      local lair = Registry.get(tonumber(a[2] or ""))
      if not lair then reply({ ok = false }); return end
      local inst, why = Instance.create(lair, { pressures = list(a[3]), party_n = tonumber(a[4] or "") or 1 })
      if not inst then reply({ ok = false, why = why }); return end
      reply(inst_info(inst))
    elseif sub == "inst" then
      local inst = Instance.get(tonumber(a[2] or ""))
      if not inst then reply({ ok = false }); return end
      reply(inst_info(inst))
    elseif sub == "plan" then
      local inst = Instance.get(tonumber(a[2] or ""))
      if not (inst and inst.pop) then reply({ ok = false }); return end
      local budget, elites, units, arch = 0, 0, 0, {}
      for _, r in pairs(inst.pop.rooms) do
        local plan = r.plan or {}
        budget = budget + (plan.budget or 0)
        for _, s in ipairs(plan.spawns or {}) do
          units = units + 1
          if s.elite then elites = elites + 1 end
        end
      end
      for _, id in pairs(inst.archetypes or {}) do arch[id] = (arch[id] or 0) + 1 end
      reply({ ok = true, budget = budget, elites = elites, units = units, archetypes = arch })
    elseif sub == "pressures" then
      local p = storage.players[1] or {}
      storage.players[1] = p
      p.pressures = list(a[2])
      reply({ ok = true, pressures = p.pressures })
    elseif sub == "adapt_set" then
      local t = storage.hive.adaptation
      if a[2] == "none" then for k in pairs(t) do t[k] = nil end
      else t[a[2]] = tonumber(a[3] or "") or 0 end
      reply({ ok = true, tally = t })
    elseif sub == "adapt" then
      reply({ ok = true, tally = storage.hive.adaptation, pick = Adapt.pick(acfg, storage.hive.adaptation) or "none" })
    elseif sub == "units" then
      local inst = Instance.get(tonumber(a[2] or ""))
      local surface = inst and inst.surface_index and game.get_surface(inst.surface_index)
      if not surface then reply({ ok = false }); return end
      local names = {}
      for _, e in ipairs(surface.find_entities_filtered({ type = "unit" })) do names[e.name] = (names[e.name] or 0) + 1 end
      reply({ ok = true, names = names })
    elseif sub == "activate" then
      local inst = Instance.get(tonumber(a[2] or ""))
      if not (inst and inst.pop) then reply({ ok = false }); return end
      local n = 0
      for id in pairs(inst.pop.rooms) do Spawn.activate(inst, id); n = n + 1 end
      reply({ ok = true, rooms = n })
    elseif sub == "codex" then
      player = game.players[tonumber(a[2] or "") or 1]
      local p = player and storage.players[player.index]
      reply({ ok = p ~= nil, codex = p and p.codex or {} })
    elseif sub == "credit" then
      local idx = tonumber(a[4] or "") or 1
      local p = storage.players[idx] or {}
      storage.players[idx] = p
      p.codex = p.codex or { kills = {}, seen = { themes = {}, affixes = {}, bosses = {} } }
      p.codex.kills[a[2]] = (p.codex.kills[a[2]] or 0) + (tonumber(a[3] or "") or 0)
      reply({ ok = true, kills = p.codex.kills[a[2]], bonus = Codex.bonus(ccfg, p.codex.kills[a[2]]) })
    elseif sub == "hit" then
      player = game.players[1]
      local c = player and player.character
      if not c then reply({ ok = false, why = "no character" }); return end
      local s = c.surface
      local pos = s.find_non_colliding_position(a[2], { c.position.x + 8, c.position.y }, 10, 0.5)
      local u = s.create_entity({ name = a[2], position = pos, force = "enemy" })
      local before = u.health
      u.damage(tonumber(a[3]), player.force, a[4], c)
      local lost = before - (u.valid and u.health or 0)
      if u.valid then u.destroy() end
      reply({ ok = true, lost = lost })
    elseif sub == "hall" then
      reply({ ok = true, top = Codex.top(storage.hall, ccfg.hall_size) })
    elseif sub == "incursion" then
      local lair = Registry.get(tonumber(a[2] or ""))
      if not (lair and lair.entity and lair.entity.valid) then reply({ ok = false }); return end
      lair.state = "raging"
      local s = lair.entity.surface
      for _, d in ipairs({ { 80, 0 }, { -80, 0 }, { 0, 80 }, { 0, -80 }, { 120, 120 } }) do
        local wpos = s.find_non_colliding_position("gun-turret", { lair.position.x + d[1], lair.position.y + d[2] }, 30, 1)
        if wpos and s.create_entity({ name = "gun-turret", position = wpos, force = "player" }) then break end
      end
      local group, made, target = Meta.incursion(lair)
      if not group then reply({ ok = false, why = made }); return end
      reply({ ok = true, members = #group.members, made = made, target = target.name,
        command = group.command and group.command.type or -1, attack = defines.command.attack_area })
    elseif sub == "incursion_tick" then
      settings.global["bd-enable-incursions"] = { value = a[2] == "on" }
      local before = storage.incursions.count or 0
      storage.incursions.next_tick = game.tick
      Meta.tick_60(); Meta.tick_60()
      reply({ ok = true, count = (storage.incursions.count or 0) - before })
    elseif sub == "speaker" then
      local lair = Registry.get(tonumber(a[2] or ""))
      player = game.players[1]
      if not (lair and player and player.character) then reply({ ok = false }); return end
      local pos = lair.entity.surface.find_non_colliding_position("character", { lair.position.x + 10, lair.position.y }, 10, 0.5)
      player.teleport(pos, lair.entity.surface)
      Meta.tick_60()
      reply({ ok = true, destructible = player.character.destructible })
    elseif sub == "party_place" then
      local lair = Registry.get(tonumber(a[2] or ""))
      if not (lair and lair.entity and lair.entity.valid) then reply({ ok = false }); return end
      local s = lair.entity.surface
      local n = 0
      for _, pl in pairs(game.connected_players) do
        n = n + 1
        local pos = s.find_non_colliding_position("character", { lair.position.x + 4 + 2 * n, lair.position.y + 3 }, 10, 0.5)
          or s.find_non_colliding_position("character", lair.position, 30, 0.5)
        if pl.character and pos then pl.teleport(pos, s); pl.character.destructible = false end
      end
      for _, f in pairs(game.forces) do
        if f.name ~= "player" then f.set_cease_fire("player", true); game.forces.player.set_cease_fire(f, true) end
      end
      reply({ ok = true, players = n })
    elseif sub == "exit_all" then
      local n = 0
      for _, pl in pairs(game.connected_players) do
        if Instance.at_surface(pl.physical_surface_index) and Instance.exit(pl) then n = n + 1 end
      end
      reply({ ok = true, exited = n })
    elseif sub == "kill" then
      local inst = Instance.get(tonumber(a[2] or ""))
      local surface = inst and inst.surface_index and game.get_surface(inst.surface_index)
      if not surface then reply({ ok = false }); return end
      local killers = {}
      for _, pl in pairs(game.connected_players) do
        if pl.character and pl.physical_surface_index == inst.surface_index then killers[#killers + 1] = pl.character end
      end
      local n, want = 0, tonumber(a[3] or "") or 10
      for _, e in ipairs(surface.find_entities_filtered({ type = "unit", force = "bd-brood", limit = want })) do
        n = n + 1
        local c = killers[(n - 1) % math.max(1, #killers) + 1]
        e.die(c and c.force or "player", c)
      end
      reply({ ok = true, killed = n })
    elseif sub == "players" then
      local out = {}
      for _, pl in pairs(game.connected_players) do
        local inst = Instance.at_surface(pl.physical_surface_index)
        out[#out + 1] = { name = pl.name, surface = pl.physical_surface.name, inst = inst and inst.id or 0 }
      end
      reply({ ok = true, players = out, tick = game.tick })
    elseif sub == "boss_xp" then
      local inst = Instance.get(tonumber(a[2] or ""))
      local b = inst and inst.boss
      local e = b and b.entity
      reply({ ok = inst ~= nil, xp = (e and e.valid) and Boss.xp(inst, e) or 0, xp_mult = inst and inst.xp_mult or 1 })
    elseif sub == "satchel" then
      reply({ ok = true, size = #Satchel.get(game.players[1]) })
    elseif sub == "heat_click" then
      local f = game.players[1].gui.screen.bd_lair_preview
      local cb = f and f.bd_heat and f.bd_heat.bd_heat_grid["bd_heat_" .. (a[2] or "")]
      if not cb then reply({ ok = false }); return end
      cb.state = not cb.state
      Preview.on_gui_checked_state_changed({ element = cb, player_index = 1 })
      reply({ ok = true, pressures = storage.players[1].pressures })
    elseif sub == "heat_label" then
      local f = game.players[1].gui.screen.bd_lair_preview
      local l = f and f.bd_heat and f.bd_heat.bd_heat_total
      reply({ ok = l ~= nil, heat = l and l.caption[2] or "" })
    elseif sub == "delver" then
      local tab = tonumber(a[2] or "") or 0
      if tab == 0 then Delver.close(game.players[1]); reply({ ok = true }); return end
      Delver.open(game.players[1], tab)
      local t = find(game.players[1].gui.screen.bd_delver, a[3] or "")
      reply({ ok = t ~= nil, cells = t and #t.children or -1 })
    else
      reply({ ok = false, why = "unknown subcommand" })
    end
  end, { admin = true })
end

return M8
