-- SHIFT+F on a lair entrance opens its preview.
local Registry = require("scripts.lair.registry")
local Preview = require("scripts.gui.lair_preview")
local Instance = require("scripts.dungeon.instance")
local Portal = require("scripts.dungeon.portal")
local Caches = require("scripts.dungeon.caches")
local Echo = require("scripts.dungeon.echo")

local Interact = {}
local PREFIX = "bd-lair-entrance-"

local function on_portal(player)
  local entity = player.selected
  if not (entity and entity.valid and entity.name == Portal.NAME) then return end
  if not player.can_reach_entity(entity) then
    player.create_local_flying_text({ text = { "bd.lair-out-of-reach" }, create_at_cursor = true })
    return
  end
  Instance.exit(player)
end

local CACHES = { ["bd-brood-cache"] = Caches.open, ["bd-echo-cache"] = Echo.take }

local function on_cache(player, open)
  local entity = player.selected
  if not (entity and entity.valid and CACHES[entity.name]) then return end
  if not (player.character and player.can_reach_entity(entity)) then
    player.create_local_flying_text({ text = { "bd.lair-out-of-reach" }, create_at_cursor = true })
    return
  end
  local inst = Instance.at_surface(entity.surface.index)
  if inst then open(player, inst, entity) end
end

function Interact.on_interact(e)
  local proto = e.selected_prototype
  if proto and proto.name == Portal.NAME then return on_portal(game.get_player(e.player_index)) end
  if proto and CACHES[proto.name] then return on_cache(game.get_player(e.player_index), CACHES[proto.name]) end
  if not (proto and proto.name:sub(1, #PREFIX) == PREFIX) then return end
  local player = game.get_player(e.player_index)
  local entity = player and player.selected
  if not (entity and entity.valid and entity.name == proto.name) then return end
  local lair = Registry.at_position(entity.surface.index, entity.position)
  if not lair then return end
  if not (player.character and player.can_reach_entity(entity)) then
    player.create_local_flying_text({ text = { "bd.lair-out-of-reach" }, create_at_cursor = true })
    return
  end
  Preview.open(player, lair)
end

return Interact
