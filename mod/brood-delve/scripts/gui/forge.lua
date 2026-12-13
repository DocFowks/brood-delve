-- Relic Forge panel, anchored to the right of the forge's container GUI: salvage the relic in the
-- forge into Resonant Dust, or reroll one of its affixes for dust (cost doubles each reroll).
local cfg = require("prototypes.config.relics")
local hash = require("scripts.core.hash")
local Relic = require("scripts.relics.gen")
local Items = require("scripts.relics.items")
local Format = require("scripts.rpg.format")

local Forge = {}
local NAME = "bd_forge"

local function forge_of(player)
  local e = player.opened
  if player.opened_gui_type == defines.gui_type.entity and e and e.valid and e.name == cfg.forge then return e end
end

local function relic_stack(entity)
  local stack = entity.get_inventory(defines.inventory.chest)[1]
  return stack, Items.read(stack)
end

function Forge.show(player)
  local old = player.gui.relative[NAME]
  if old then old.destroy() end
  local entity = forge_of(player)
  if not entity then return end
  local frame = player.gui.relative.add({ type = "frame", name = NAME, direction = "vertical", caption = { "bd-forge.title" },
    anchor = { gui = defines.relative_gui_type.container_gui, position = defines.relative_gui_position.right, name = cfg.forge } })
  frame.style.maximal_width = 300
  local dust = player.get_item_count(cfg.dust)
  frame.add({ type = "label", caption = { "bd-forge.dust", "[item=" .. cfg.dust .. "]", tostring(dust) } })
  local _, r = relic_stack(entity)
  if not r then
    local l = frame.add({ type = "label", caption = { "bd-forge.empty" } })
    l.style.single_line = false
    l.style.maximal_width = 270
    return
  end
  local c = Relic.rarity(cfg, r.rarity).color
  frame.add({ type = "label", style = "caption_label",
    caption = string.format("[color=%.2f,%.2f,%.2f]%s[/color]", c[1], c[2], c[3], r.name) })
  local desc = frame.add({ type = "label", caption = Relic.describe(cfg, r) })
  desc.style.single_line = false
  desc.style.maximal_width = 270
  frame.add({ type = "line" })
  frame.add({ type = "button", tags = { bd_forge = "salvage" }, style = "red_button",
    caption = { "bd-forge.salvage", tostring(Relic.salvage_value(cfg, r)) } })
  local cost = Relic.reroll_cost(cfg, r)
  local head = frame.add({ type = "label", caption = { "bd-forge.reroll-head", tostring(cost) } })
  head.style.single_line = false
  head.style.maximal_width = 270
  for i, a in ipairs(r.affixes) do
    local def
    for _, x in ipairs(cfg.affixes) do if x.id == a.id then def = x end end
    frame.add({ type = "button", tags = { bd_forge = "reroll", i = i }, enabled = dust >= cost,
      caption = { "", { "bd-forge.reroll" }, " ", { "bd-affix." .. a.id, Format.effect(def.effects[1], a.value) } } }).style.horizontally_stretchable = true
  end
end

function Forge.salvage(player)
  local entity = forge_of(player)
  if not entity then return false end
  local stack, r = relic_stack(entity)
  if not r then return false end
  local n = Relic.salvage_value(cfg, r)
  stack.clear()
  local got = player.insert({ name = cfg.dust, count = n })
  if got < n then
    player.physical_surface.spill_item_stack({ position = player.physical_position,
      stack = { name = cfg.dust, count = n - got }, enable_looted = true })
  end
  player.print({ "bd-forge.salvaged", r.name, tostring(n) })
  return true, n
end

function Forge.reroll(player, i)
  local entity = forge_of(player)
  if not entity then return false end
  local stack, r = relic_stack(entity)
  if not (r and r.affixes[i]) then return false end
  local cost = Relic.reroll_cost(cfg, r)
  if player.get_item_count(cfg.dust) < cost then player.print({ "bd-forge.no-dust", tostring(cost) }); return false end
  local new = Relic.reroll(cfg, r, i, hash.combine(r.seed, "reroll", r.rerolls))
  if not new then player.print({ "bd-forge.no-affix" }); return false end
  player.remove_item({ name = cfg.dust, count = cost })
  Items.write(stack, new)
  player.print({ "bd-forge.rerolled", r.name, tostring(cost) })
  return true, new
end

function Forge.on_gui_opened(e)
  if e.entity and e.entity.valid and e.entity.name == cfg.forge then
    local player = game.get_player(e.player_index)
    if player then Forge.show(player) end
  end
end

--- Cursor or inventory changes while a forge is open (the relic was put in or taken out).
function Forge.on_inventory_changed(e)
  local player = game.get_player(e.player_index)
  if player and forge_of(player) then Forge.show(player) end
end

function Forge.on_gui_click(e)
  local el = e.element
  if not (el and el.valid and el.tags and el.tags.bd_forge) then return end
  local player = game.get_player(e.player_index)
  if not player then return end
  if el.tags.bd_forge == "salvage" then Forge.salvage(player) else Forge.reroll(player, el.tags.i) end
  Forge.show(player)
end

return Forge
