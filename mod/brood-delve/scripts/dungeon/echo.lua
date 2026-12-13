-- Death in a dungeon and Echo Caches. On death the character's inventories and the satchel (after the
-- bd-death-penalty) go into an Echo Cache left where the player fell. It persists until its owner takes
-- it back, also through later runs of the same lair (same spot when the plan is the same, else the
-- antechamber); if the lair disappears its content is put in a chest at the old entrance.
-- storage.echo_caches[lair_id][player_index] = { items, satchel (LuaInventory), gx, gy, digest, entity? }
local cfg = require("prototypes.config.population")
local Death = require("scripts.dungeon.death_rules")
local Materialize = require("scripts.dungeon.materialize")
local Satchel = require("scripts.dungeon.satchel")
local Fx = require("scripts.fx.fx")

local Echo = {}

local CHAR_INVENTORIES = {
  defines.inventory.character_armor, defines.inventory.character_guns, defines.inventory.character_ammo,
  defines.inventory.character_main, defines.inventory.character_trash,
}

local function grow(inv)
  if inv.count_empty_stacks() == 0 then inv.resize(#inv + cfg.echo.grow_slots) end
end

--- Moves a stack (item data kept) into an empty slot of `inv`, growing it when full.
local function move_into(inv, stack)
  grow(inv)
  local slot = inv.find_empty_stack()
  return slot and slot.transfer_stack(stack)
end

local function record(lair_id, index)
  storage.echo_caches[lair_id] = storage.echo_caches[lair_id] or {}
  local rec = storage.echo_caches[lair_id][index]
  if not rec then
    rec = { items = game.create_inventory(cfg.echo.grow_slots), satchel = game.create_inventory(cfg.echo.grow_slots) }
    storage.echo_caches[lair_id][index] = rec
  end
  return rec
end

local function place(inst, rec, surface, index, position)
  if rec.entity and rec.entity.valid then return rec.entity end
  local pos = surface.find_non_colliding_position(cfg.echo.entity, position, 8, 0.5) or position
  local entity = surface.create_entity({ name = cfg.echo.entity, position = pos, force = "neutral" })
  if not entity then return nil end
  entity.destructible, entity.minable_flag = false, false
  rec.entity, rec.owner = entity, index
  Fx.attach("echo-cache", entity, "caches")
  local player = game.get_player(index)
  rendering.draw_text({ text = { "bd.echo-label", player and player.name or tostring(index) }, surface = surface,
    target = { entity = entity, offset = { 0, -1.6 } }, color = { 0.75, 0.6, 1 }, scale = 1, alignment = "center" })
  return entity
end

--- on_pre_player_died in a dungeon. `inst` is the instance of the player's surface.
function Echo.on_death(player, inst)
  local char = player.character
  if not (char and char.valid) then return end
  local rec = record(inst.lair_id, player.index)
  for _, id in ipairs(CHAR_INVENTORIES) do
    local inv = char.get_inventory(id)
    if inv then
      for i = 1, #inv do
        local stack = inv[i]
        if stack.valid_for_read then move_into(rec.items, stack) end
      end
    end
  end
  -- items with data (relics) move as stacks, kept or lost by the same rule as one plain item
  local mode = settings.global["bd-death-penalty"].value
  local sat = Satchel.get(player)
  for i = 1, #sat do
    local stack = sat[i]
    if stack.valid_for_read and stack.is_item_with_tags then
      local kept = Death.penalty(mode, { { name = stack.name, count = stack.count } })
      if kept[1] and kept[1].count > 0 then move_into(rec.satchel, stack) else stack.clear() end
    end
  end
  local kept = Death.penalty(mode, Satchel.contents(player))
  sat.clear()
  for _, it in ipairs(kept) do
    grow(rec.satchel)
    rec.satchel.insert({ name = it.name, count = it.count, quality = it.quality })
  end
  local pos = char.position
  rec.gx, rec.gy = math.floor(pos.x) - inst.ox * 32, math.floor(pos.y) - inst.oy * 32
  rec.digest = inst.digest
  if rec.entity and rec.entity.valid then rec.entity.destroy() end
  rec.entity = nil
  place(inst, rec, char.surface, player.index, pos)
  player.print({ "bd.echo-left" })
end

--- Instance ready: re-creates the lair's Echo Caches (same spot when the plan is the same).
function Echo.restore(inst, surface, fallback)
  local list = storage.echo_caches[inst.lair_id]
  if not list then return end
  for index, rec in pairs(list) do
    local same = rec.digest == inst.digest and rec.gx
    local pos = same and Materialize.world(inst, rec.gx, rec.gy) or fallback
    rec.entity = nil
    place(inst, rec, surface, index, pos)
  end
end

local function give(player, stack)
  local char = player.character
  for _, id in ipairs(CHAR_INVENTORIES) do
    if id ~= defines.inventory.character_trash then
      local inv = char.get_inventory(id)
      if inv then
        local slot = inv.find_empty_stack(stack.name)
        if slot and slot.can_set_stack(stack) and slot.transfer_stack(stack) then return true end
      end
    end
  end
  local n = char.insert(stack)
  if n >= stack.count then stack.clear(); return true end
  stack.count = stack.count - n
  player.physical_surface.spill_item_stack({ position = player.physical_position, stack = stack, enable_looted = true })
  stack.clear()
  return false
end

--- SHIFT + F on an Echo Cache. Only its owner can take it back.
function Echo.take(player, inst, entity)
  local list = storage.echo_caches[inst.lair_id] or {}
  local index, rec
  for i, r in pairs(list) do if r.entity == entity then index, rec = i, r end end
  if not rec then return false end
  if index ~= player.index or not player.character then
    local owner = game.get_player(index)
    player.create_local_flying_text({ text = { "bd.echo-not-yours", owner and owner.name or "?" }, position = entity.position })
    return false
  end
  for i = 1, #rec.items do
    local stack = rec.items[i]
    if stack.valid_for_read then give(player, stack) end
  end
  for i = 1, #rec.satchel do
    local stack = rec.satchel[i]
    if stack.valid_for_read then Satchel.put_stack(player, stack) end
  end
  rec.items.destroy(); rec.satchel.destroy()
  list[index] = nil
  if not next(list) then storage.echo_caches[inst.lair_id] = nil end
  entity.destroy()
  Fx.play("cache-open", player.physical_surface, player.physical_position)
  player.print({ "bd.echo-taken" })
  return true
end

--- The lair is gone (M7 purge, or its entrance destroyed): the content goes to chests at the entrance.
function Echo.on_lair_removed(lair)
  local list = storage.echo_caches[lair.id]
  if not list then return end
  local surface = game.get_surface(lair.surface_index)
  for _, rec in pairs(list) do
    for _, inv in ipairs({ rec.items, rec.satchel }) do
      if surface then
        for i = 1, #inv do
          local stack = inv[i]
          if stack.valid_for_read then
            surface.spill_item_stack({ position = lair.position, stack = stack, enable_looted = true })
          end
        end
      end
      inv.destroy()
    end
  end
  storage.echo_caches[lair.id] = nil
end

return Echo
