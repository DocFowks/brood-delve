-- RPG actions (shared by the GUI, keys and commands), the remote interface and the commands:
--   /bd-delver, /bd-respec, /bd-xp <n> (admin)
--   /bd-dev-rpg (admin, JSON replies for tools/factorio_rcon.py):
--     state | grant <n> | talent <id> [n] | respec | respawn | foreign <modifier> <delta>
--     hit <entity> [elite] | kill <entity> [by=character|turret] | mask | charm | recall | drones | stats
local tcfg = require("prototypes.config.talents")
local rcfg = require("prototypes.config.rpg")
local Xp = require("scripts.rpg.xp")
local Talents = require("scripts.rpg.talents")
local Stats = require("scripts.rpg.stats")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local Notify = require("scripts.rpg.notify")
local Progress = require("scripts.rpg.progress")
local Powers = require("scripts.rpg.powers")
local Damage = require("scripts.rpg.damage")
local Where = require("scripts.rpg.where")
local Satchel = require("scripts.dungeon.satchel")
local Delver = require("scripts.gui.delver")
local RelicCmd = require("scripts.relics.commands")
local Equip = require("scripts.relics.equip")

local Rpg = {}

function Rpg.rank(player, id)
  local p = Profile.get(player.index)
  local ok, why = Talents.rank_up(tcfg, rcfg, p, id)
  if not ok then player.print({ "bd-gui.rank-refused-" .. why }); return false, why end
  Apply.refresh(player)
  Notify.changed(player)
  return true
end

function Rpg.respec(player)
  if Where.dungeon(player.physical_surface_index) then player.print({ "bd.respec-in-dungeon" }); return false end
  local p = Profile.get(player.index)
  Talents.respec(p)
  Apply.refresh(player)
  Powers.trim_companions(player, p)
  player.print({ "bd.respec-done", tostring(Talents.available(tcfg, rcfg, p)) })
  Notify.changed(player)
  return true
end

local POWERS = { mask = Powers.mask, charm = Powers.charm, recall = Powers.recall }
function Rpg.power(player, name)
  local fn = POWERS[name]
  return fn and fn(player)
end

local function on_key(name)
  return function(e)
    local player = game.get_player(e.player_index)
    if player then Rpg.power(player, name) end
  end
end
Rpg.on_mask, Rpg.on_charm, Rpg.on_recall = on_key("mask"), on_key("charm"), on_key("recall")

function Rpg.on_gui_click(e)
  Delver.on_gui_click(e, { rank = Rpg.rank, respec = Rpg.respec, power = Rpg.power, relic = RelicCmd.on_slot })
end

--- New player, or one joining: profile and stats in place.
function Rpg.on_player_ready(e)
  local player = game.get_player(e.player_index)
  if player then Profile.get(player.index); Apply.refresh(player); Notify.changed(player) end
end

function Rpg.on_player_respawned(e)
  local player = game.get_player(e.player_index)
  if player then Apply.refresh(player); Notify.changed(player) end
end

--- After a migration / mod update: every player gets profile, stats and forces in place.
function Rpg.init_all()
  Powers.thrall_force()
  for _, player in pairs(game.players) do Profile.get(player.index); Apply.refresh(player) end
end

-- Remote interface -----------------------------------------------------------------------------

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

function Rpg.remote()
  return {
    grant_xp = function(player_index, amount)
      local player = game.get_player(player_index)
      if not (player and type(amount) == "number" and amount > 0) then return 0 end
      return Progress.grant(player, amount, true)
    end,
    get_profile = function(player_index)
      local p = Profile.peek(player_index)
      if not p then return nil end
      return { level = p.level, xp = p.xp, xp_to_next = Xp.to_next(rcfg, p.level),
               points = Talents.available(tcfg, rcfg, p), talents = copy(p.talents), relics = Equip.list(p) }
    end,
  }
end

-- Commands -------------------------------------------------------------------------------------

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function first_player()
  for _, p in pairs(game.connected_players) do return p end
end

local function character_mods(c)
  local out = {}
  for _, m in ipairs(Stats.MODIFIERS) do out[m] = c[m] end
  return out
end

local function state(player)
  local p = Profile.get(player.index)
  local c = player.character
  local st = Apply.stats(p)
  return {
    level = p.level, xp = p.xp, points = Talents.available(tcfg, rcfg, p), talents = p.talents,
    target = st.mods, dmg = st.dmg, val = st.val, flags = st.flags,
    applied = p.applied and p.applied.mods or {}, mods = c and character_mods(c) or nil,
    destructible = c and c.destructible, health = c and c.health, max_health = c and c.max_health,
    unit = c and c.unit_number, companions = #p.companions, drones = #(p.drones or {}),
    satchel = #Satchel.get(player), surface = player.physical_surface.name,
    thralls = table_size(storage.thralls),
  }
end

local function nearest_enemy_unit(player, radius)
  local c = player.character
  local best, bd
  for _, u in ipairs(c.surface.find_entities_filtered({ position = c.position, radius = radius, type = "unit" })) do
    if Where.hostile(player.force, u.force) and not u.name:find("%-elite$") then
      local d = (u.position.x - c.position.x) ^ 2 + (u.position.y - c.position.y) ^ 2
      if not bd or d < bd then best, bd = u, d end
    end
  end
  return best
end

local function spawn_near(player, name, force)
  local c = player.character
  local pos = c.surface.find_non_colliding_position(name, { c.position.x + 6, c.position.y }, 10, 0.5)
  return pos and c.surface.create_entity({ name = name, position = pos, force = force or "enemy" })
end

local DEV = {}

function DEV.state(player) return state(player) end

function DEV.grant(player, a) return { levels = Progress.grant(player, tonumber(a[2]) or 0, true), state = state(player) } end

function DEV.talent(player, a)
  local n, res = tonumber(a[3]) or 1, {}
  for i = 1, n do
    local ok, why = Rpg.rank(player, a[2])
    res[i] = ok and "ok" or why
  end
  return { results = res, state = state(player) }
end

function DEV.respec(player)
  local ok = Rpg.respec(player)
  return { ok = ok, state = state(player) }
end

--- A new character (as after a respawn), then the periodic check.
function DEV.respawn(player)
  local c = player.character
  local pos, surface = c.position, c.surface
  player.character = nil
  c.destroy()
  player.teleport(pos, surface)
  player.create_character()
  Apply.tick()
  return state(player)
end

function DEV.foreign(player, a)
  local c = player.character
  c[a[2]] = c[a[2]] + (tonumber(a[3]) or 0)
  return state(player)
end

--- Damages a fresh enemy with the character as cause; reports the health drop and the extra calls.
--- hit <entity> <amount> [elite]: elite registers the target as an elite (Executioner).
function DEV.hit(player, a)
  local e = spawn_near(player, a[2])
  if not e then return { error = "spawn" } end
  if a[4] == "elite" then storage.elites[e.unit_number] = { inst = 0, affix = "test", entity = e } end
  local before, calls0, extra0 = e.health, Damage.stats.calls, Damage.stats.extra
  local dealt = e.damage(tonumber(a[3]) or 10, player.force, "physical", nil, player.character)
  local res = { before = before, after = e.valid and e.health or 0, dealt = dealt,
                calls = Damage.stats.calls - calls0, extra = Damage.stats.extra - extra0,
                bonus = Apply.stats(Profile.get(player.index)).dmg }
  if e.valid then storage.elites[e.unit_number] = nil; e.destroy() end
  return res
end

--- Kills a fresh enemy by the character, or by a turret built by the player; reports the xp gained.
function DEV.kill(player, a)
  local e = spawn_near(player, a[2])
  if not e then return { error = "spawn" } end
  local p = Profile.get(player.index)
  local before = { level = p.level, xp = p.xp }
  local cause = player.character
  if a[3] == "turret" then
    local c = player.character
    local pos = c.surface.find_non_colliding_position("gun-turret", { c.position.x - 6, c.position.y }, 10, 1)
    cause = c.surface.create_entity({ name = "gun-turret", position = pos, force = player.force })
    cause.last_user = player
  end
  local max_health = e.max_health
  e.die(player.force, cause)
  if a[3] == "turret" and cause.valid then cause.destroy() end
  return { before = before, after = { level = p.level, xp = p.xp }, max_health = max_health,
           expected = Xp.kill(rcfg, max_health, false) * settings.global["bd-xp-multiplier"].value }
end

--- Damages the character (no cause); reports the health drop (Glass Cannon).
function DEV.hurt(player, a)
  local c = player.character
  local before = c.health
  local dealt = c.damage(tonumber(a[2]) or 10, "enemy", "physical")
  return { before = before, after = c.valid and c.health or 0, dealt = dealt }
end

function DEV.mask(player) return { ok = Powers.mask(player), state = state(player) } end

function DEV.charm(player)
  local u = nearest_enemy_unit(player, rcfg.abilities.charm.range)
  if not u then return { error = "no unit" } end
  player.selected = u
  local ok = Powers.charm(player)
  return { ok = ok, force = u.valid and u.force.name, unit = u.valid and u.unit_number, state = state(player) }
end

function DEV.recall(player) return { ok = Powers.recall(player), state = state(player) } end

function DEV.drones(player)
  Powers.tick_drones()
  local p = Profile.get(player.index)
  local owners = 0
  for _, d in ipairs(p.drones or {}) do
    if d.valid and d.combat_robot_owner == player.character then owners = owners + 1 end
  end
  return { drones = #(p.drones or {}), owned = owners }
end

--- Cost of the damage handler per hit: n character hits on a far enemy, handler on vs off.
--- The target is out of the bonus path (no talents needed): the measure is the dispatch and checks.
function DEV.bench(player, a)
  local n = tonumber(a[2]) or 2000
  local e = spawn_near(player, "behemoth-biter")
  if not e then return { error = "spawn" } end
  e.destructible = true
  local function run(off)
    Damage.off = off
    local prof = helpers.create_profiler()
    for _ = 1, n do
      e.damage(0.001, player.force, "physical", nil, player.character)
      e.health = e.max_health
    end
    prof.stop()
    Damage.off = nil
    return prof
  end
  local base, with = run(true), run(false)
  e.destroy()
  return { n = n, base = { "", base }, with = { "", with } }
end

--- Opens the Delver window on a tab (RCON has no player for /bd-delver).
function DEV.gui(player, a)
  if a[2] == "close" then Delver.close(player) else Delver.open(player, tonumber(a[2]) or 1) end
  return { window = player.gui.screen[Delver.NAME] ~= nil, hud = player.gui.left.bd_hud ~= nil }
end

function DEV.stats() return { calls = Damage.stats.calls, extra = Damage.stats.extra } end

function Rpg.register(cmds)
  cmds:register("bd-delver", function(ctx) if ctx.player then Delver.toggle(ctx.player) end end)
  cmds:register("bd-respec", function(ctx) if ctx.player then Rpg.respec(ctx.player) end end)
  cmds:register("bd-xp", function(ctx)
    local n = tonumber(ctx.parameter or "")
    if not (ctx.player and n and n > 0) then ctx.reply({ "bd.xp-usage" }); return end
    Progress.grant(ctx.player, n, true)
  end, { admin = true })
  cmds:register("bd-dev-rpg", function(ctx)
    local a = args(ctx.parameter)
    local player = ctx.player or first_player()
    local fn = DEV[a[1] or ""]
    if not (fn and player and player.character) then ctx.reply("{\"error\":\"usage or no player\"}"); return end
    local res = fn(player, a)
    if a[1] == "bench" then
      -- LuaProfiler values are localised strings: print them through the player's locale
      ctx.reply({ "", "{\"n\":" .. res.n .. ",\"base\":\"", res.base, "\",\"with\":\"", res.with, "\"}" })
      return
    end
    ctx.reply(helpers.table_to_json(res))
  end, { admin = true })
end

return Rpg
