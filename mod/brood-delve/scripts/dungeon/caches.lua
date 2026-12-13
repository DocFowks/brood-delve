-- Brood Caches: placed when the instance is ready, opened with SHIFT + F. Each player rolls their own
-- loot once per cache (deterministic per run seed, cache id and player index); it goes to the satchel.
-- inst.caches[id] = { entity, major, opened = { [player_index] = true }, fx }
local cfg = require("prototypes.config.population")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local Drops = require("scripts.relics.drops")
local lcfg = require("prototypes.config.loot")
local Loot = require("scripts.loot.roll")
local Materialize = require("scripts.dungeon.materialize")
local Satchel = require("scripts.dungeon.satchel")
local Fx = require("scripts.fx.fx")
local Rooms = require("scripts.dungeon.rooms")

local Caches = {}

function Caches.place(inst, surface)
  inst.caches = {}
  local ids = {}
  for id in pairs(inst.pop.rooms) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, rid in ipairs(ids) do
    for _, c in ipairs(inst.pop.rooms[rid].plan.caches) do
      local entity = surface.create_entity({ name = cfg.caches.entity, position = Materialize.world(inst, c.x, c.y),
        force = "neutral" })
      if entity then
        entity.destructible, entity.minable_flag = false, false
        inst.caches[c.id] = { entity = entity, major = c.major, kind = c.kind, opened = {},
          fx = Fx.attach("brood-cache", entity, "caches") }
      end
    end
  end
end

local function find(inst, entity)
  for id, c in pairs(inst.caches or {}) do
    if c.entity == entity then return id, c end
  end
end

local function describe(items)
  local t = { "" }
  for i, it in ipairs(items) do
    if #t >= 18 then break end
    t[#t + 1] = (i > 1 and "  " or "") .. "[item=" .. it.name .. "] ×" .. it.count
  end
  return t
end

--- Major-cache listeners: f(player, seed) -> extra item {name, count} or nil (M7 schematics).
Caches.on_major = {}

--- Opens a cache for a player. Returns the loot list, or nil when already opened / not a cache.
function Caches.open(player, inst, entity)
  local id, c = find(inst, entity)
  if not id then return nil end
  if c.opened[player.index] then
    player.create_local_flying_text({ text = { "bd.cache-empty" }, position = entity.position })
    return nil
  end
  c.opened[player.index] = true
  local seed = Loot.seed(inst.run_seed, id, player.index)
  local mult = settings.global["bd-loot-multiplier"].value * (1 + (Apply.stats(Profile.get(player.index)).val.loot_mult or 0))
    * (inst.reward_mult or 1)
  local items, relic
  if c.kind then
    -- archetype caches (rest nest ammo): handed over directly, no relic
    items = Rooms.kind_loot(c.kind, inst, seed)
    for _, it in ipairs(items) do player.insert(it) end
  else
    items = Loot.roll(lcfg, { tier = inst.tier, theme = inst.theme, major = c.major, seed = seed, mult = mult })
    Satchel.add(player, items)
    relic = Drops.cache(player, inst, seed, c.major, mult)
    if c.major then
      for _, f in ipairs(Caches.on_major) do
        local extra = f(player, seed)
        if extra then items[#items + 1] = extra end
      end
    end
    local coins = Rooms.cache_coins(player, inst, c.major)
    if coins > 0 then items[#items + 1] = { name = "coin", count = coins } end
  end
  Fx.play("cache-open", entity.surface, entity.position)
  player.create_local_flying_text({ text = describe(items), position = entity.position, time_to_live = 240 })
  player.print({ "", { "bd.cache-looted" }, " ", describe(items) })
  local all = true
  for index in pairs(inst.members or {}) do if not c.opened[index] then all = false end end
  if all and c.fx and c.fx.valid then c.fx.destroy(); c.fx = nil end
  return items, relic
end

return Caches
