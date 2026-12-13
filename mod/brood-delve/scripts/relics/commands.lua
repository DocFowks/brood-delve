-- Relic commands and handlers:
--   /bd-relic <rarity> [base] [tier] (admin): a relic into the player's inventory.
--   /bd-dev-relic (admin, JSON replies for tools/factorio_rcon.py): give, equip, unequip, list, drop,
--     forge, salvage, reroll, satchel, clear.
local cfg = require("prototypes.config.relics")
local hash = require("scripts.core.hash")
local Relic = require("scripts.relics.gen")
local Items = require("scripts.relics.items")
local Equip = require("scripts.relics.equip")
local Forge = require("scripts.gui.forge")
local Apply = require("scripts.rpg.apply")
local Notify = require("scripts.rpg.notify")
local Profile = require("scripts.rpg.profile")
local Satchel = require("scripts.dungeon.satchel")
local Drops = require("scripts.relics.drops")
local Caches = require("scripts.dungeon.caches")
local Instance = require("scripts.dungeon.instance")
local Loot = require("scripts.loot.roll")
local Progress = require("scripts.rpg.progress")

local Cmd = {}

--- Equip / unequip click on relic slot i (Delver window). Re-applies the stats on change.
function Cmd.on_slot(player, i)
  local ok, why = Equip.click(player, i)
  if ok then
    Apply.refresh(player)
    Notify.changed(player)
  elseif why then
    player.create_local_flying_text({ text = { why }, create_at_cursor = true })
  end
  return ok
end

local function args(s)
  local out = {}
  for w in (s or ""):gmatch("%S+") do out[#out + 1] = w end
  return out
end

local function new_relic(player, a, i)
  local rarity, base = a[i], a[i + 1] ~= "-" and a[i + 1] or nil
  if not Relic.rarity(cfg, rarity or "") then return nil end
  if base and not Relic.base(cfg, base) then return nil end
  local seed = tonumber(a[i + 3]) or hash.combine(game.tick, player.index, "relic-cmd")
  return Relic.roll(cfg, { seed = seed, tier = tonumber(a[i + 2]) or 5, base = base, rarity = rarity })
end

local function into_main(player, r)
  local ok = false
  Items.with_new(r, function(stack)
    local slot = player.get_main_inventory().find_empty_stack()
    ok = slot ~= nil and slot.transfer_stack(stack)
  end)
  return ok
end

local function mods(player)
  local c = player.character
  local out = {}
  for _, m in ipairs({ "character_health_bonus", "character_running_speed_modifier", "character_crafting_speed_modifier",
                       "character_reach_distance_bonus", "character_inventory_slots_bonus",
                       "character_maximum_following_robot_count_bonus" }) do
    out[m] = c and c[m]
  end
  return out
end

local function state(player)
  local p = Profile.get(player.index)
  local st = Apply.stats(p)
  local list = Equip.list(p)
  return { equipped = list, sets = Relic.active_sets(cfg, list), mods = mods(player), dmg = st.dmg, val = st.val,
           flags = st.flags, applied = p.applied and p.applied.mods, dust = player.get_item_count(cfg.dust),
           main_relics = (function()
             local n, inv = 0, player.get_main_inventory()
             for k = 1, #inv do if Items.read(inv[k]) then n = n + 1 end end
             return n
           end)() }
end

local DEV = {}

--- give <rarity> <base|-> [tier] [seed]: a relic into the main inventory.
function DEV.give(player, a)
  local r = new_relic(player, a, 2)
  if not r then return { error = "rarity/base" } end
  return { ok = into_main(player, r), relic = r }
end

--- equip <rarity> <base> [tier] [seed]: rolls a relic into the cursor then clicks its slot.
function DEV.equip(player, a)
  local r = new_relic(player, a, 2)
  if not r then return { error = "rarity/base" } end
  local i
  for k, s in ipairs(Equip.slots()) do if s.base == r.base then i = k end end
  player.clear_cursor()
  Items.with_new(r, function(stack) player.cursor_stack.transfer_stack(stack) end)
  local ok = Cmd.on_slot(player, i)
  player.clear_cursor()
  return { ok = ok, state = state(player) }
end

--- equip a relic in the cursor into a slot of another base: must be refused.
function DEV.wrong(player)
  local r = Relic.roll(cfg, { seed = 1, tier = 1, base = "charm", rarity = "common" })
  player.clear_cursor()
  Items.with_new(r, function(stack) player.cursor_stack.transfer_stack(stack) end)
  local ok, why = Equip.click(player, 2)
  player.clear_cursor()
  return { ok = ok, why = why }
end

function DEV.unequip(player, a)
  return { ok = Cmd.on_slot(player, tonumber(a[2]) or 1), state = state(player) }
end

function DEV.list(player) return state(player) end

--- drop <seed> <tier> <chance>: the pure drop roll (determinism checks).
function DEV.drop(_, a)
  return { relic = Relic.drop(cfg, { seed = tonumber(a[2]) or 1, tier = tonumber(a[3]) or 1, chance = tonumber(a[4]) or 1 }) or false }
end

--- satchel: relics in the satchel (with their full tables).
function DEV.satchel(player)
  local inv, out = Satchel.get(player), {}
  for k = 1, #inv do
    local r = Items.read(inv[k])
    if r then out[#out + 1] = r end
  end
  return { relics = out }
end

--- forge <rarity> [base]: builds a forge by the player, puts a relic in it and opens it.
function DEV.forge(player, a)
  local c = player.character
  local surface = c.surface
  local f = surface.find_entities_filtered({ name = cfg.forge, position = c.position, radius = 12 })[1]
  if not f then
    local pos = surface.find_non_colliding_position(cfg.forge, { c.position.x + 4, c.position.y }, 10, 1)
    f = surface.create_entity({ name = cfg.forge, position = pos, force = player.force })
  end
  local r = new_relic(player, a, 2)
  local slot = f.get_inventory(defines.inventory.chest)[1]
  slot.clear()
  if r then Items.with_new(r, function(stack) slot.transfer_stack(stack) end) end
  player.opened = f
  return { forge = f.valid, relic = r, panel = player.gui.relative.bd_forge ~= nil }
end

function DEV.salvage(player)
  local ok, n = Forge.salvage(player)
  Forge.show(player)
  return { ok = ok, dust = n, state = state(player) }
end

function DEV.reroll(player, a)
  local before = Items.read(player.opened and player.opened.valid and player.opened.get_inventory(defines.inventory.chest)[1])
  local ok, r = Forge.reroll(player, tonumber(a[2]) or 1)
  Forge.show(player)
  return { ok = ok, before = before or false, after = r or false, dust = player.get_item_count(cfg.dust) }
end

function DEV.dust(player, a)
  player.insert({ name = cfg.dust, count = tonumber(a[2]) or 100 })
  return { dust = player.get_item_count(cfg.dust) }
end

--- setall <set>: every equipped relic joins set <set> (tags rewritten), then the stats are re-applied.
function DEV.setall(player, a)
  local inv = Equip.inventory(player.index)
  for k = 1, #inv do
    local r = Items.read(inv[k])
    if r then r.set = a[2]; Items.write(inv[k], r) end
  end
  Apply.refresh(player)
  return state(player)
end

local function satchel_names(player)
  local inv, out = Satchel.get(player), {}
  for k = 1, #inv do
    local r = Items.read(inv[k])
    if r then out[#out + 1] = r.name end
  end
  return out
end

--- caches <instance>: opens every cache of the instance; for each, the relic got and the one expected
--- from the seed (Relic.drop on Loot.seed of the cache and player).
function DEV.caches(player, a)
  local inst = Instance.get(tonumber(a[2] or ""))
  if not inst then return { error = "instance" } end
  local ids = {}
  for id in pairs(inst.caches or {}) do ids[#ids + 1] = id end
  table.sort(ids)
  local out = {}
  for _, id in ipairs(ids) do
    local c = inst.caches[id]
    if c.entity and c.entity.valid then
      local mult = Progress.loot_mult(player, inst)
      local want = Relic.drop(cfg, { seed = Loot.seed(inst.run_seed, id, player.index), tier = inst.tier + (inst.ilvl_bonus or 0),
        chance = (c.major and cfg.drops.major_cache or cfg.drops.generic_cache) * mult })
      player.teleport(c.entity.surface.find_non_colliding_position("character", c.entity.position, 4, 0.5), c.entity.surface)
      local _, got = Caches.open(player, inst, c.entity)
      out[#out + 1] = { id = id, major = c.major or false, got = got and got.name or false, want = want and want.name or false }
    end
  end
  return { caches = out, satchel = satchel_names(player) }
end

--- elites <instance>: kills every elite of the instance by the character; expected relics from the seed.
function DEV.elites(player, a)
  local inst = Instance.get(tonumber(a[2] or ""))
  if not inst then return { error = "instance" } end
  local list = {}
  for _, rec in pairs(storage.elites) do
    if rec.inst == inst.id and rec.key and rec.entity and rec.entity.valid then list[#list + 1] = rec end
  end
  table.sort(list, function(x, y) return x.key < y.key end)
  local before, out = #satchel_names(player), {}
  for _, rec in ipairs(list) do
    local want = Relic.drop(cfg, { seed = hash.combine(inst.run_seed, "elite", rec.key, player.index),
                                   tier = inst.tier + (inst.ilvl_bonus or 0),
                                   chance = cfg.drops.elite * Progress.loot_mult(player, inst) })
    rec.entity.die(player.force, player.character)
    out[#out + 1] = { key = rec.key, want = want and want.name or false }
  end
  local names = satchel_names(player)
  return { elites = out, satchel = names, new = #names - before }
end

--- translate: asks the client to translate the description of the first equipped relic (result in
--- storage.bd_dev_translation, see Cmd.on_string_translated); translated: the last result.
function DEV.translate(player)
  local r = Equip.list(storage.players[player.index])[1]
  if not r then return { error = "nothing equipped" } end
  storage.bd_dev_translation = { id = player.request_translation(Relic.describe(cfg, r)), base = r.base }
  return { id = storage.bd_dev_translation.id, locale = player.locale }
end

function DEV.translated(player)
  local t = storage.bd_dev_translation or {}
  return { done = t.result ~= nil, translated = t.translated or false, result = t.result or "", base = t.base,
           locale = player.locale }
end

--- tosatchel <rarity> <base>: a relic straight into the satchel (death / Echo Cache checks).
function DEV.tosatchel(player, a)
  local r = new_relic(player, a, 2)
  if not r then return { error = "rarity/base" } end
  Drops.give(player, r)
  return { relic = r }
end

--- forgestate: what the open forge holds and the player's dust.
function DEV.forgestate(player)
  local e = player.opened
  local r = e and e.valid and e.name == cfg.forge and Items.read(e.get_inventory(defines.inventory.chest)[1])
  return { relic = r or false, dust = player.get_item_count(cfg.dust), panel = player.gui.relative.bd_forge ~= nil }
end

--- clear: unequips everything (destroyed) and removes relics from the main inventory.
function DEV.clear(player)
  local inv = Equip.inventory(player.index)
  inv.clear()
  local main = player.get_main_inventory()
  for k = 1, #main do if Items.read(main[k]) then main[k].clear() end end
  player.remove_item({ name = cfg.dust, count = 100000 })
  Apply.refresh(player)
  return state(player)
end

function Cmd.on_string_translated(e)
  local t = storage.bd_dev_translation
  if t and t.id == e.id then t.result, t.translated = e.result, e.translated end
end

--- /bd-dev-relic bench <n>: n unequip + equip cycles of a 4-relic build (Apply.refresh each time).
local function bench(player, n)
  local inv = Equip.inventory(player.index)
  local tmp = game.create_inventory(#inv)
  local prof = helpers.create_profiler()
  for _ = 1, n do
    for k = 1, #inv do tmp[k].swap_stack(inv[k]) end
    Apply.refresh(player)
    for k = 1, #inv do inv[k].swap_stack(tmp[k]) end
    Apply.refresh(player)
  end
  prof.stop()
  prof.divide(n * 2)
  tmp.destroy()
  return prof
end

function Cmd.register(cmds)
  cmds:register("bd-relic", function(ctx)
    local a = args(ctx.parameter)
    local r = ctx.player and new_relic(ctx.player, a, 1)
    if not r then ctx.reply({ "bd.relic-usage" }); return end
    if into_main(ctx.player, r) then ctx.reply({ "bd.relic-given", r.name }) else ctx.reply({ "bd.relic-no-room" }) end
  end, { admin = true })
  cmds:register("bd-dev-relic", function(ctx)
    local a = args(ctx.parameter)
    local player = ctx.player or game.connected_players[1] or game.get_player(1)
    if a[1] == "bench" and player and player.character then
      -- LuaProfiler values are localised strings: printed through the player's locale
      ctx.reply({ "", "{\"per_change\":\"", bench(player, tonumber(a[2]) or 200), "\"}" })
      return
    end
    local fn = DEV[a[1] or ""]
    if not (fn and player and player.character) then ctx.reply("{\"error\":\"usage or no player\"}"); return end
    ctx.reply(helpers.table_to_json(fn(player, a)))
  end, { admin = true })
end

return Cmd
