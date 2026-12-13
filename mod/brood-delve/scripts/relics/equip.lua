-- Equipped relics: one script inventory per player (players[i].relics), one slot per base (charm,
-- sigil, totem, core) plus free slots when the startup setting bd-relic-base-slots is above 4.
local cfg = require("prototypes.config.relics")
local Relic = require("scripts.relics.gen")
local Items = require("scripts.relics.items")

local Equip = {}

--- Slot list: { base = id } (typed) or { base = nil } (free).
function Equip.slots()
  local out = {}
  for _, b in ipairs(cfg.bases) do out[#out + 1] = { base = b.id } end
  local n = math.max(cfg.base_slots, settings.startup["bd-relic-base-slots"].value)
  for _ = #out + 1, n do out[#out + 1] = {} end
  return out
end

function Equip.inventory(index)
  local p = storage.players[index]
  if not p then p = {}; storage.players[index] = p end
  local n = #Equip.slots()
  if not (p.relics and p.relics.valid) then p.relics = game.create_inventory(n)
  elseif #p.relics < n then p.relics.resize(n) end
  return p.relics
end

--- Relic tables of the equipped relics (no inventory created).
function Equip.list(p)
  local out = {}
  local inv = p and p.relics
  if inv and inv.valid then
    for i = 1, #inv do
      local r = Items.read(inv[i])
      if r then out[#out + 1] = r end
    end
  end
  return out
end

--- Every effect of the equipped relics and their sets, with values (for Stats.total).
function Equip.effects(p)
  local list, out = Equip.list(p), {}
  for _, r in ipairs(list) do
    for _, e in ipairs(Relic.effects(cfg, r)) do out[#out + 1] = e end
  end
  for _, e in ipairs(Relic.set_effects(cfg, list)) do out[#out + 1] = e end
  return out
end

--- Click on slot i: equip the relic in the cursor (swapping), or unequip into the main inventory.
--- Returns true when something changed, or false, locale key.
function Equip.click(player, i)
  local inv = Equip.inventory(player.index)
  local slot_def = Equip.slots()[i]
  local slot, cursor = inv[i], player.cursor_stack
  if not (slot and slot_def) then return false end
  if cursor and cursor.valid_for_read then
    local r = Items.read(cursor)
    if not r then return false, "bd.relic-not-relic" end
    if slot_def.base and r.base ~= slot_def.base then return false, "bd.relic-wrong-slot" end
    return slot.swap_stack(cursor) and true or false, "bd.relic-not-relic"
  end
  if not slot.valid_for_read then return false end
  local main = player.get_main_inventory()
  local dest = main and main.find_empty_stack()
  if dest then dest.transfer_stack(slot)
  else
    player.physical_surface.spill_item_stack({ position = player.physical_position, stack = slot, enable_looted = true })
    slot.clear()
  end
  return true
end

return Equip
