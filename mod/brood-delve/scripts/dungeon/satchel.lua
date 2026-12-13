-- Satchel: per-player script inventory holding the dungeon loot until it is secured on the way out.
local cfg = require("prototypes.config.population")

local Satchel = {}

local function profile(index)
  local p = storage.players[index]
  if not p then p = {}; storage.players[index] = p end
  return p
end

--- The player's satchel inventory (created on first use, persists in the save).
function Satchel.get(player)
  local p = profile(player.index)
  if not (p.satchel and p.satchel.valid) then p.satchel = game.create_inventory(cfg.satchel.slots) end
  return p.satchel
end

--- Plain item list { {name, count, quality} } sorted by name.
function Satchel.contents(player)
  local list = Satchel.get(player).get_contents()
  table.sort(list, function(a, b) return a.name < b.name end)
  return list
end

local function spill(player, stack)
  local surface = player.physical_surface
  surface.spill_item_stack({ position = player.physical_position, stack = stack, enable_looted = true })
end

--- Adds plain items; what does not fit is spilled at the player's feet. Returns the list added.
function Satchel.add(player, items)
  local inv = Satchel.get(player)
  for _, it in ipairs(items) do
    local stack = { name = it.name, count = it.count, quality = it.quality }
    local n = inv.insert(stack)
    if n < it.count then stack.count = it.count - n; spill(player, stack) end
  end
  return items
end

--- Moves a stack (its item data kept: relic tags) into `target` (LuaInventory or LuaControl).
--- Returns true when the whole stack moved; what moved is removed from `stack`.
function Satchel.move_stack(stack, target)
  if stack.is_item_with_tags then
    local inv = target.object_name == "LuaInventory" and target or target.get_main_inventory()
    local slot = inv and inv.find_empty_stack()
    return slot ~= nil and slot.transfer_stack(stack)
  end
  local n = target.insert(stack)
  if n >= stack.count then stack.clear(); return true end
  if n > 0 then stack.count = stack.count - n end
  return false
end

--- Puts a stack into the player's satchel; what does not fit is spilled at their feet.
function Satchel.put_stack(player, stack)
  if not Satchel.move_stack(stack, Satchel.get(player)) and stack.valid_for_read then
    player.physical_surface.spill_item_stack({ position = player.physical_position, stack = stack, enable_looted = true })
    stack.clear()
  end
end

--- Moves the satchel into the character's inventory; the rest goes into a wooden chest next to the
--- player (or on the ground). Item data (relic tags) is kept. Returns the number of items secured.
function Satchel.secure(player)
  local p = storage.players[player.index]
  local inv = p and p.satchel
  if not (inv and inv.valid) or inv.is_empty() then return 0 end
  local total, chest = 0, nil
  local surface = player.physical_surface
  for i = 1, #inv do
    local stack = inv[i]
    if stack.valid_for_read then
      total = total + stack.count
      if not Satchel.move_stack(stack, player) then
        if not chest then
          local pos = surface.find_non_colliding_position(cfg.satchel.overflow_chest, player.physical_position, 8, 1)
          chest = pos and surface.create_entity({ name = cfg.satchel.overflow_chest, position = pos, force = player.force })
        end
        if not (chest and Satchel.move_stack(stack, chest.get_inventory(defines.inventory.chest))) and stack.valid_for_read then
          surface.spill_item_stack({ position = player.physical_position, stack = stack, enable_looted = true })
          stack.clear()
        end
      end
    end
  end
  inv.clear()
  player.print({ "bd.satchel-secured", tostring(total) })
  return total
end

return Satchel
