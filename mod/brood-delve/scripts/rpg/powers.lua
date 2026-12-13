-- Active abilities at runtime: Pheromone Mask (stealth), Charm (companions on the bd-thralls force),
-- Recall, Escape Artist's teleport shield, Drone Swarm, Cartographer. State lives in the profile
-- (abilities, companions, drones, invuln_until, shielded) and storage.thralls[unit_number].
local rcfg = require("prototypes.config.rpg")
local dcfg = require("prototypes.config.dungeon")
local A = require("scripts.rpg.abilities")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local Notify = require("scripts.rpg.notify")
local Where = require("scripts.rpg.where")
local Instance = require("scripts.dungeon.instance")
local Spawn = require("scripts.dungeon.spawn")

local Powers = {}

local function deny(player, msg) player.print(msg); return false end
local function seconds(ticks) return tostring(math.ceil(ticks / 60)) end
local function dist(a, b) local dx, dy = a.x - b.x, a.y - b.y; return math.sqrt(dx * dx + dy * dy) end

-- Forces -------------------------------------------------------------------------------------

--- bd-thralls: friend of every player force, enemy of the biters (enemy and bd-brood).
function Powers.thrall_force()
  local f = game.forces[rcfg.thrall_force] or game.create_force(rcfg.thrall_force)
  for _, other in pairs(game.forces) do
    if other ~= f and (other.name == "player" or #other.players > 0) then
      f.set_friend(other, true); other.set_friend(f, true)
      f.set_cease_fire(other, true); other.set_cease_fire(f, true)
    end
  end
  return f
end

-- Shield: the character is indestructible (ignored by enemies) while masked or just teleported -------

local function wants_shield(p, tick)
  return A.active(p.abilities, "mask", tick) or (p.invuln_until or 0) > tick
end

function Powers.update_shield(player, p)
  local c = player.character
  if not (c and c.valid) then p.shielded = nil; return end
  if wants_shield(p, game.tick) then
    if c.destructible then c.destructible = false; p.shielded = c.unit_number end
  elseif p.shielded then
    if p.shielded == c.unit_number then c.destructible = true end
    p.shielded = nil
  end
  if not A.active(p.abilities, "mask", game.tick) and p.mask_render then
    if p.mask_render.valid then p.mask_render.destroy() end
    p.mask_render = nil
  end
end

--- on_nth_tick 10: shields that should end.
function Powers.tick_shields()
  for _, player in pairs(game.connected_players) do
    local p = storage.players[player.index]
    if p and (p.shielded or p.mask_render) then Powers.update_shield(player, p) end
  end
end

-- Mask -----------------------------------------------------------------------------------------

function Powers.mask(player)
  local p = Profile.get(player.index)
  local st = Apply.stats(p)
  if not st.val.mask_ticks then return deny(player, { "bd.power-need-talent", { "bd-talent.name-pheromone_mask" } }) end
  local c = player.character
  if not c then return false end
  if player.vehicle then return deny(player, { "bd.power-in-vehicle" }) end
  local duration = math.floor(st.val.mask_ticks * (1 + (st.val.mask_mult or 0)))
  if not A.use(p.abilities, "mask", game.tick, duration, st.val.mask_cooldown) then
    return deny(player, { "bd.power-cooldown", seconds(A.ready_in(p.abilities, "mask", game.tick)) })
  end
  Powers.update_shield(player, p)
  p.mask_render = rendering.draw_circle({ color = { 0.04, 0.16, 0.07, 0.12 }, radius = 1.1, filled = true,
    target = c, surface = c.surface, draw_on_ground = true, time_to_live = duration })
  player.print({ "bd.mask-on", seconds(duration) })
  Notify.changed(player)
  return true
end

--- Any attack by the masked player (or entering a vehicle) ends the mask.
function Powers.break_mask(player)
  local p = Profile.peek(player.index)
  if not (p and A.stop(p.abilities, "mask", game.tick)) then return end
  Powers.update_shield(player, p)
  player.print({ "bd.mask-broken" })
  Notify.changed(player)
end

function Powers.on_driving_changed(e)
  local player = game.get_player(e.player_index)
  if player and player.vehicle then Powers.break_mask(player) end
end

-- Charm ----------------------------------------------------------------------------------------

local function follow(unit, c)
  local cmd = unit.commandable
  if cmd then
    cmd.set_command({ type = defines.command.go_to_location, destination_entity = c,
      radius = rcfg.abilities.charm.follow_radius, distraction = defines.distraction.by_enemy })
  end
end

local function drop_companion(index, unit_number)
  local p = storage.players[index]
  if not (p and p.companions) then return end
  for i, id in ipairs(p.companions) do
    if id == unit_number then table.remove(p.companions, i); return end
  end
end

--- Kills the oldest companions beyond the profile's limit (after a respec, or a new charm).
function Powers.trim_companions(player, p)
  local max = Apply.stats(p).val.companions or 0
  while #p.companions > max do
    local id = table.remove(p.companions, 1)
    local th = storage.thralls[id]
    storage.thralls[id] = nil
    if th and th.entity.valid then th.entity.die() end
  end
end

function Powers.charm(player)
  local cfg = rcfg.abilities.charm
  local p = Profile.get(player.index)
  local st = Apply.stats(p)
  if (p.talents.charm or 0) <= 0 then return deny(player, { "bd.power-need-talent", { "bd-talent.name-charm" } }) end
  local c = player.character
  if not c then return false end
  local target = player.selected
  if not (target and target.valid and target.type == "unit" and Where.hostile(player.force, target.force)) then
    return deny(player, { "bd.charm-no-target" })
  end
  if storage.elites[target.unit_number] or target.name:find("%-elite$") then return deny(player, { "bd.charm-elite" }) end
  if target.surface_index ~= c.surface_index or dist(c.position, target.position) > cfg.range then
    return deny(player, { "bd.charm-too-far", tostring(cfg.range) })
  end
  if not A.use(p.abilities, "charm", game.tick, 0, cfg.cooldown) then
    return deny(player, { "bd.power-cooldown", seconds(A.ready_in(p.abilities, "charm", game.tick)) })
  end
  Spawn.release(target)
  target.force = Powers.thrall_force()
  storage.thralls[target.unit_number] = { owner = player.index, entity = target }
  script.register_on_object_destroyed(target)
  p.companions[#p.companions + 1] = target.unit_number
  Powers.trim_companions(player, p)
  follow(target, c)
  player.print({ "bd.charm-ok", { "entity-name." .. target.name }, tostring(#p.companions), tostring(st.val.companions) })
  Notify.changed(player)
  return true
end

--- on_nth_tick follow_period: companions far from their owner walk back to them; near them, they
--- attack the closest enemy (an idle unit does not engage by itself).
function Powers.tick_companions()
  local cfg = rcfg.abilities.charm
  for id, th in pairs(storage.thralls) do
    local u = th.entity
    if not u.valid then
      storage.thralls[id] = nil
      drop_companion(th.owner, id)
    else
      local player = game.get_player(th.owner)
      local c = player and player.character
      local cmd = u.commandable
      if c and cmd and c.surface_index == u.surface_index and not cmd.distraction_command then
        if dist(c.position, u.position) > cfg.follow_radius * 2 then
          follow(u, c)
        else
          local foe = u.surface.find_nearest_enemy({ position = u.position, max_distance = cfg.engage_radius, force = u.force })
          if foe then
            cmd.set_command({ type = defines.command.attack, target = foe, distraction = defines.distraction.by_enemy })
          end
        end
      end
    end
  end
end

function Powers.on_object_destroyed(e)
  local th = e.useful_id and storage.thralls[e.useful_id]
  if not th then return end
  storage.thralls[e.useful_id] = nil
  drop_companion(th.owner, e.useful_id)
end

-- Recall, teleport shield, Cartographer -----------------------------------------------------------

function Powers.recall(player)
  local p = Profile.get(player.index)
  if not Apply.stats(p).flags.recall then
    return deny(player, { "bd.power-need-talent", { "bd-talent.name-escape_artist" } })
  end
  local inst = Instance.at_surface(player.physical_surface_index)
  if not inst then return deny(player, { "bd.dungeon-not-inside" }) end
  -- shrine boon free_recall: the Recall is not spent
  if not Apply.stats(p).flags.recall_free and not A.recall(p.abilities, tostring(inst.id)) then
    return deny(player, { "bd.recall-used" })
  end
  player.print({ "bd.recall-ok" })
  Instance.exit(player)
  Notify.changed(player)
  return true
end

--- Cartographer: charts a dungeon, chunk by chunk so the secret rooms stay off the map (a cell is a chunk).
function Powers.reveal(force, surface, inst)
  local m = dcfg.surface.margin_chunks
  local x0, y0 = (inst.ox - m) * 32, (inst.oy - m) * 32
  if inst.secret_cells and next(inst.secret_cells) then
    for cy = 0, inst.hc - 1 do
      for cx = 0, inst.wc - 1 do
        if not inst.secret_cells[(cx - m) .. ":" .. (cy - m)] then
          force.chart(surface, { { x0 + cx * 32 + 1, y0 + cy * 32 + 1 }, { x0 + cx * 32 + 31, y0 + cy * 32 + 31 } })
        end
      end
    end
  else
    force.chart(surface, { { x0, y0 }, { x0 + inst.wc * 32, y0 + inst.hc * 32 } })
  end
end

--- on_player_changed_surface: stats, teleport shield and map reveal.
function Powers.on_changed_surface(e)
  local player = game.get_player(e.player_index)
  if not player then return end
  Apply.refresh(player)
  local p = Profile.get(player.index)
  local st = Apply.stats(p)
  local inst = Where.dungeon(player.physical_surface_index)
  if st.flags.teleport_shield and (inst or Where.dungeon(e.surface_index)) then
    p.invuln_until = game.tick + rcfg.teleport_invulnerable
    Powers.update_shield(player, p)
  end
  if st.flags.reveal and inst and inst.wc then
    Powers.reveal(player.force, player.physical_surface, inst)
    player.print({ "bd.map-revealed" })
  end
  Notify.changed(player)
end

-- Drone Swarm ------------------------------------------------------------------------------------

--- on_nth_tick drones.period: vanilla defenders follow the player in a dungeon.
function Powers.tick_drones()
  local cfg = rcfg.drones
  for _, player in pairs(game.connected_players) do
    local p = Profile.peek(player.index)
    local c = player.character
    if p and c and Apply.stats(p).flags.drones and Where.dungeon(c.surface_index) then
      local alive = {}
      for _, d in ipairs(p.drones or {}) do if d.valid then alive[#alive + 1] = d end end
      local max = cfg.max + (Apply.stats(p).val.drones_bonus or 0)
      for i = 1, math.min(cfg.count, max - #alive) do
        local d = c.surface.create_entity({ name = cfg.name, force = player.force,
          position = { c.position.x + i - (cfg.count + 1) / 2, c.position.y - 1 } })
        if d then d.combat_robot_owner = c; alive[#alive + 1] = d end
      end
      p.drones = alive
    end
  end
end

return Powers
