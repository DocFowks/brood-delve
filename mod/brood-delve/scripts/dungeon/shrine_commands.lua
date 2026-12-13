-- /bd-dev-m6c: shrines and boons, for tools/factorio_rcon.py (admin, JSON replies).
--   info <inst>              shrines (room, offers, choices) and the first player's boons and stats
--   offer <inst>             the first player's offer at the first shrine
--   pick <inst> <boon|first> the first player takes a boon (first = first on offer)
--   goto <inst>              first player next to the first shrine
--   stats                    first player's totals (dmg, val, flags, mods)
local Instance = require("scripts.dungeon.instance")
local Shrine = require("scripts.dungeon.shrine")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")

local ShrineCommands = {}

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function first_shrine(inst)
  local best
  for id in pairs(inst.shrines or {}) do if not best or id < best then best = id end end
  return best
end

local function stats(player)
  local st = Apply.stats(Profile.get(player.index))
  return { dmg = st.dmg, val = st.val, flags = st.flags, mods = st.mods }
end

function ShrineCommands.register(cmds)
  cmds:register("bd-dev-m6c", function(ctx)
    local a = args(ctx.parameter)
    local sub = a[1]
    local reply = function(t) ctx.reply(helpers.table_to_json(t)) end
    local player = game.connected_players[1]
    if sub == "stats" then
      if not player then reply({ ok = false }); return end
      reply(stats(player)); return
    end
    local inst = Instance.get(tonumber(a[2] or ""))
    if not (inst and inst.state ~= "generating") then reply({ ok = false, why = "no ready instance" }); return end
    local room = first_shrine(inst)
    if sub == "info" then
      local out = { ok = true, shrines = {} }
      for id, s in pairs(inst.shrines or {}) do
        out.shrines[#out.shrines + 1] = { room = id, entity = s.entity and s.entity.valid or false,
          offers = s.offers, chosen = s.chosen }
      end
      if player then out.boons = Profile.get(player.index).boons; out.gui = player.gui.screen.bd_shrine ~= nil end
      reply(out)
    elseif sub == "offer" then
      if not (room and player) then reply({ ok = false }); return end
      reply({ ok = true, room = room, offer = Shrine.offer(inst, room, player) })
    elseif sub == "pick" then
      if not (room and player) then reply({ ok = false }); return end
      local id = a[3] == "first" and Shrine.offer(inst, room, player)[1] or a[3]
      reply({ ok = Shrine.pick(player, inst, room, id), boon = id, stats = stats(player) })
    elseif sub == "goto" then
      local s = room and inst.shrines[room]
      if not (s and s.entity and s.entity.valid and player) then reply({ ok = false }); return end
      local surf = s.entity.surface
      local p = surf.find_non_colliding_position("character", { s.entity.position.x + 2, s.entity.position.y + 2 }, 10, 0.5)
      player.teleport(p, surf)
      reply({ ok = true, x = p.x, y = p.y, room = room })
    else
      reply({ ok = false, why = "unknown subcommand" })
    end
  end)
end

return ShrineCommands
