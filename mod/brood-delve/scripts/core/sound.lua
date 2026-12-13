-- Event sounds (prototypes/config/sounds.lua) played to one player, a force or a map position; invalid
-- paths are skipped. Also the dungeon ambience: each player inside an instance hears its theme's loop.
local cfg = require("prototypes.config.sounds")

local Sound = {}

local function path(key, sub)
  local v = cfg[key]
  if type(v) == "table" then v = v[sub] end
  if type(v) == "string" and helpers.is_valid_sound_path(v) then return v end
end

function Sound.player(player, key, sub)
  local p = path(key, sub)
  if p and player.valid then player.play_sound({ path = p }) end
end

function Sound.force(force, key, sub)
  local p = path(key, sub)
  if p then force.play_sound({ path = p }) end
end

--- Positional: heard by players of that surface near `position`.
function Sound.at(surface, position, key, sub)
  local p = path(key, sub)
  if p and surface and surface.valid then surface.play_sound({ path = p, position = position }) end
end

--- Ambience pass (every second). `theme_of(surface_index)` returns the instance theme or nil. A player
--- (re)starts the loop on entering an instance surface, then every `ambient_period` ticks while inside.
--- storage.ambient[player_index] = { surface, next_tick }.
function Sound.tick_ambient(theme_of)
  local state = storage.ambient
  for _, player in pairs(game.connected_players) do
    local si = player.physical_surface_index
    local theme = theme_of(si)
    local cur = state[player.index]
    if not theme then
      state[player.index] = nil
    elseif not cur or cur.surface ~= si or game.tick >= cur.next_tick then
      local p = path("ambient", theme)
      if p then player.play_sound({ path = p }) end
      state[player.index] = { surface = si, next_tick = game.tick + cfg.ambient_period }
    end
  end
end

return Sound
