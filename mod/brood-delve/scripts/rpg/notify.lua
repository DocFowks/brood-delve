-- Profile change notifications: the GUI of a changed player is refreshed once, on the next tick.
-- The dirty set lives in storage (GUI is game state: a local table would desync joining players).
local Notify = { listeners = {} }

--- Registers a GUI refresher (load time, control.lua).
function Notify.on(fn) Notify.listeners[#Notify.listeners + 1] = fn end

function Notify.changed(player)
  storage.gui_dirty = storage.gui_dirty or {}
  storage.gui_dirty[player.index] = true
end

--- on_nth_tick 1.
function Notify.flush()
  local dirty = storage.gui_dirty
  if not (dirty and next(dirty)) then return end
  storage.gui_dirty = {}
  for index in pairs(dirty) do
    local player = game.get_player(index)
    if player and player.connected then
      for _, fn in ipairs(Notify.listeners) do fn(player) end
    end
  end
end

return Notify
