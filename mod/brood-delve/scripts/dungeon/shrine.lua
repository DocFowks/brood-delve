-- Shrines (M6c): a treasure room with a golden carving. Every player who walks in is offered a few boons
-- (seeded per run, room and player; Deep Delver adds one) and picks one. Boons live in
-- storage.players[i].boons[instance id] and go through Stats.total (Apply.extra) like relics; they are lost
-- when the player leaves the dungeon or dies.
-- inst.shrines = { [room id] = { entity, offers = { [player] = { ids } }, chosen = { [player] = id } } }
local bcfg = require("prototypes.config.boons")
local tcfg = require("prototypes.config.talents")
local B = require("scripts.dungeon.gen.boons")
local Materialize = require("scripts.dungeon.materialize")
local Spawn = require("scripts.dungeon.spawn")
local Rooms = require("scripts.dungeon.rooms")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local Powers = require("scripts.rpg.powers")

local Shrine = {}

local GUI = "bd_shrine"

local TREE_OF = {}
for _, n in ipairs(tcfg.nodes) do TREE_OF[n.id] = n.tree end

local function trees(p)
  local out = {}
  for id, rank in pairs(p.talents or {}) do
    local t = TREE_OF[id]
    if t and rank > 0 then out[t] = (out[t] or 0) + rank end
  end
  return out
end

--- Boons offered to a player at a shrine (computed once, then kept).
function Shrine.offer(inst, room_id, player)
  local s = inst.shrines[room_id]
  local offer = s.offers[player.index]
  if not offer then
    local p = Profile.get(player.index)
    offer = B.offer(bcfg, { seed = inst.run_seed, room = room_id, player = player.index,
      n = B.count(bcfg, Apply.stats(p).flags.deep_delver), trees = trees(p) })
    s.offers[player.index] = offer
  end
  return offer
end

function Shrine.close(player)
  if player.gui.screen[GUI] then player.gui.screen[GUI].destroy() end
end

function Shrine.open(player, inst, room_id)
  Shrine.close(player)
  local s = inst.shrines[room_id]
  if not s or s.chosen[player.index] then return end
  local frame = player.gui.screen.add({ type = "frame", name = GUI, direction = "vertical", caption = { "bd-shrine.title" } })
  frame.auto_center = true
  frame.add({ type = "label", caption = { "bd-shrine.help" } })
  local row = frame.add({ type = "flow", name = "cards", direction = "horizontal" })
  row.style.horizontal_spacing = 8
  for _, id in ipairs(Shrine.offer(inst, room_id, player)) do
    local b = B.get(bcfg, id)
    local card = row.add({ type = "frame", direction = "vertical", style = "inside_shallow_frame_with_padding" })
    card.style.width = 172
    card.style.vertically_stretchable = true
    local icon = card.add({ type = "sprite", sprite = b.icon, resize_to_sprite = false })
    icon.style.size = 48
    local name = card.add({ type = "label", caption = { "bd-boon." .. id } })
    name.style.font = "default-bold"
    name.style.font_color = bcfg.rarity[b.rarity].color
    card.add({ type = "label", caption = { "", "[", { "bd-boon-rarity." .. b.rarity }, "] ", { "bd-tree." .. b.tree } } })
      .style.font_color = { 0.7, 0.7, 0.7 }
    local desc = card.add({ type = "label", caption = { "bd-boon-desc." .. id } })
    desc.style.single_line = false
    desc.style.maximal_width = 160
    card.add({ type = "button", name = "bd_boon_pick", caption = { "bd-shrine.pick" }, style = "confirm_button",
      tags = { bd_inst = inst.id, bd_room = room_id, bd_boon = id } })
  end
  frame.add({ type = "button", name = "bd_shrine_close", caption = { "gui.close" } })
  frame.force_auto_center() -- centered once the cards are in (4 with Deep Delver)
  player.opened = frame
end

--- The player takes boon `id` at the shrine of `room_id`. Returns true when it was on offer.
function Shrine.pick(player, inst, room_id, id)
  local s = inst.shrines and inst.shrines[room_id]
  if not s or s.chosen[player.index] then return false end
  local ok = false
  for _, o in ipairs(Shrine.offer(inst, room_id, player)) do if o == id then ok = true end end
  if not ok then return false end
  s.chosen[player.index] = id
  local p = Profile.get(player.index)
  p.boons = p.boons or {}
  local key = tostring(inst.id)
  p.boons[key] = p.boons[key] or {}
  table.insert(p.boons[key], id)
  Apply.refresh(player)
  if Apply.stats(p).flags.reveal then Powers.reveal(player.force, player.physical_surface, inst) end
  player.print({ "bd-shrine.chosen", { "bd-boon." .. id } })
  Shrine.close(player)
  return true
end

--- Drops the boons of a player (left the dungeon, died). Returns true when some were lost.
function Shrine.drop(player)
  local p = Profile.peek(player.index)
  if not (p and p.boons and next(p.boons)) then return false end
  p.boons = {}
  Apply.refresh(player)
  player.print({ "bd-shrine.lost" })
  return true
end

-- Hooks and events ------------------------------------------------------------------------------

local function materialize(inst, surface, room, arch)
  if arch ~= "shrine" then return end
  local x, y = Rooms.room_center(inst, room)
  local e = surface.create_entity({ name = bcfg.shrine.entity, position = Materialize.world(inst, x, y), force = "neutral" })
  if e then e.destructible, e.minable_flag = false, false end
  inst.shrines = inst.shrines or {}
  inst.shrines[room.id] = { entity = e, offers = {}, chosen = {}, shown = {} }
end

local function tick(inst)
  if not inst.shrines then return end
  for _, player in pairs(game.connected_players) do
    local c = player.character
    if c and player.physical_surface_index == inst.surface_index then
      local id = Spawn.room_at(inst, c.position)
      local s = id and inst.shrines[id]
      if s and not s.chosen[player.index] and not s.shown[player.index] then
        s.shown[player.index] = true
        Shrine.open(player, inst, id)
      end
    end
  end
end

function Shrine.on_gui_opened(e)
  local entity = e.entity
  if not (entity and entity.valid and entity.name == bcfg.shrine.entity) then return end
  local player = game.get_player(e.player_index)
  local inst = Rooms.inst_of(entity.surface_index)
  if not (inst and inst.shrines) then return end
  for id, s in pairs(inst.shrines) do
    if s.entity == entity then
      if s.chosen[player.index] then player.opened = nil; player.print({ "bd-shrine.already" })
      else Shrine.open(player, inst, id) end
    end
  end
end

function Shrine.on_gui_click(e)
  local el = e.element
  if not (el and el.valid) then return end
  local player = game.get_player(e.player_index)
  if el.name == "bd_shrine_close" then Shrine.close(player)
  elseif el.name == "bd_boon_pick" then
    local inst = storage.instances[el.tags.bd_inst]
    if inst then Shrine.pick(player, inst, el.tags.bd_room, el.tags.bd_boon) end
  end
end

function Shrine.on_gui_closed(e)
  if e.element and e.element.valid and e.element.name == GUI then e.element.destroy() end
end

--- Boons stay in their dungeon: lost on the way out.
function Shrine.on_changed_surface(e)
  local player = game.get_player(e.player_index)
  if not player then return end
  local p = Profile.peek(player.index)
  if not (p and p.boons and next(p.boons)) then return end
  local inst = Rooms.inst_of(player.physical_surface_index)
  if not (inst and p.boons[tostring(inst.id)]) then
    Shrine.close(player)
    Shrine.drop(player)
  end
end

function Shrine.on_pre_player_died(e)
  local player = game.get_player(e.player_index)
  if player then Shrine.close(player); Shrine.drop(player) end
end

Rooms.hooks.materialize[#Rooms.hooks.materialize + 1] = materialize
Rooms.hooks.tick[#Rooms.hooks.tick + 1] = tick

return Shrine
