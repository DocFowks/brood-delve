-- "Descending… n %" window shown while a player's dungeon is being generated.
local Descent = {}
local NAME = "bd_descent"

function Descent.open(player, progress)
  local frame = player.gui.screen[NAME]
  if not frame then
    frame = player.gui.screen.add({ type = "frame", name = NAME, direction = "vertical", caption = { "bd.descent-title" } })
    frame.auto_center = true
    frame.add({ type = "label", name = "label" })
    frame.add({ type = "progressbar", name = "bar" }).style.horizontally_stretchable = true
  end
  Descent.update(player, progress)
end

function Descent.update(player, progress)
  local frame = player.gui.screen[NAME]
  if not frame then return end
  frame.label.caption = { "bd.descent-progress", tostring(math.floor(progress * 100)) }
  frame.bar.value = progress
end

function Descent.close(player)
  local frame = player.gui.screen[NAME]
  if frame then frame.destroy() end
end

return Descent
