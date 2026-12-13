-- Read-only satchel view (SHIFT + G or /bd-satchel).
local Satchel = require("scripts.dungeon.satchel")

local SatchelGui = {}
local NAME, CLOSE = "bd-satchel", "bd-satchel-close"

function SatchelGui.toggle(player)
  local old = player.gui.screen[NAME]
  if old then old.destroy(); return end
  local frame = player.gui.screen.add({ type = "frame", name = NAME, direction = "vertical" })
  local bar = frame.add({ type = "flow", direction = "horizontal" })
  bar.add({ type = "label", caption = { "bd.satchel-title" }, style = "frame_title" })
  bar.add({ type = "empty-widget", style = "draggable_space_header" }).style.horizontally_stretchable = true
  bar.children[2].drag_target = frame
  bar.add({ type = "sprite-button", name = CLOSE, sprite = "utility/close", style = "close_button" })
  local items = Satchel.contents(player)
  if #items == 0 then
    frame.add({ type = "label", caption = { "bd.satchel-empty" } })
  else
    local grid = frame.add({ type = "table", column_count = 10, style = "filter_slot_table" })
    for _, it in ipairs(items) do
      grid.add({ type = "sprite-button", sprite = "item/" .. it.name, number = it.count, style = "slot_button",
        elem_tooltip = { type = "item", name = it.name } })
    end
  end
  frame.add({ type = "label", caption = { "bd.satchel-hint" } }).style.single_line = false
  frame.auto_center = true
end

function SatchelGui.on_toggle(e)
  local player = game.get_player(e.player_index)
  if player then SatchelGui.toggle(player) end
end

function SatchelGui.on_gui_click(e)
  if e.element.valid and e.element.name == CLOSE then
    local player = game.get_player(e.player_index)
    if player and player.gui.screen[NAME] then player.gui.screen[NAME].destroy() end
  end
end

return SatchelGui
