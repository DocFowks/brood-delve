-- Dungeon instances: creation, stepwise generation, players in and out, lifetime.
-- States: generating -> ready <-> empty -> deleting -> (removed from storage on surface deletion).
local hash = require("scripts.core.hash")
local Log = require("scripts.core.log")
local dcfg = require("prototypes.config.dungeon")
local Generate = require("scripts.dungeon.gen.generate")
local Materialize = require("scripts.dungeon.materialize")
local Portal = require("scripts.dungeon.portal")
local Descent = require("scripts.gui.descent")
local Fx = require("scripts.fx.fx")
local Spawn = require("scripts.dungeon.spawn")
local Caches = require("scripts.dungeon.caches")
local Echo = require("scripts.dungeon.echo")
local Satchel = require("scripts.dungeon.satchel")
local Rooms = require("scripts.dungeon.rooms")
local lcfg = require("prototypes.config.lair_affixes")
local hcfg = require("prototypes.config.heat")
local Sound = require("scripts.core.sound")

local Instance = {}

local OPEN = { generating = true, ready = true, empty = true }

local function setting(name) return settings.global[name].value end

function Instance.get(id) return storage.instances[id] end

function Instance.at_surface(surface_index)
  local id = storage.instance_by_surface[surface_index]
  return id and storage.instances[id] or nil
end

function Instance.open_for_lair(lair_id)
  for _, inst in pairs(storage.instances) do
    if inst.lair_id == lair_id and OPEN[inst.state] then return inst end
  end
end

function Instance.count_open()
  local n = 0
  for _, inst in pairs(storage.instances) do if inst.state ~= "deleting" then n = n + 1 end end
  return n
end

--- The plan is fixed per (lair, tier): same lair at the same tier = same dungeon.
function Instance.layout_seed(lair) return hash.combine(lair.seed, "layout", lair.tier) end

--- Returns the open instance of the lair, or a new one; nil, reason when the limit is reached.
--- opts = { positive = extra positive lair affixes (Deep Delver), pressures = Heat pressures, party_n }.
function Instance.create(lair, opts)
  local existing = Instance.open_for_lair(lair.id)
  if existing then return existing end
  if Instance.count_open() >= setting("bd-max-instances") then return nil, "limit" end
  lair.run_count = (lair.run_count or 0) + 1
  local id = storage.next_id.instance
  storage.next_id.instance = id + 1
  local seed = Instance.layout_seed(lair)
  local inst = {
    id = id, lair_id = lair.id, run_n = lair.run_count, tier = lair.tier, theme = lair.theme,
    layout_seed = seed, run_seed = hash.combine(lair.seed, "run", lair.run_count),
    state = "generating", phase = "plan",
    waiting = {}, created_tick = game.tick,
    entrance = { surface_index = lair.surface_index, x = lair.position.x, y = lair.position.y },
  }
  Rooms.init(inst, lair, opts and opts.positive or 0, opts)
  inst.gen = Generate.start(Rooms.gen_params(inst, { seed = seed, tier = lair.tier, theme = lair.theme }), dcfg)
  storage.instances[id] = inst
  storage.instance_stats.created = storage.instance_stats.created + 1
  Log.info("instance " .. id .. " created for lair " .. lair.id .. " (run " .. inst.run_n .. ", tier "
    .. lair.tier .. ", " .. lair.theme .. ", affixes: " .. (table.concat(inst.affixes, ",") ~= "" and table.concat(inst.affixes, ",") or "-") .. ")")
  return inst
end

function Instance.progress(inst)
  if inst.phase == "plan" then return 0.4 * Generate.progress(inst.gen) end
  if inst.phase == "surface" then return 0.4 end
  if inst.phase == "chunks" then return 0.4 + 0.5 * (inst.chunk_i - 1) / (inst.wc * inst.hc) end
  if inst.phase == "entities" then return 0.9 + 0.05 * (inst.entity_i - 1) / math.max(1, #inst.entities) end
  if inst.phase == "features" then return 0.93 + 0.02 * (inst.feat_i - 1) / math.max(1, #inst.layout.rooms) end
  if inst.phase == "population" then return 0.95 + 0.05 * (inst.pop.i - 1) / math.max(1, #inst.layout.rooms) end
  return 1
end

function Instance.surface(inst)
  return inst.surface_index and game.get_surface(inst.surface_index) or nil
end

-- Players -----------------------------------------------------------------------------

local function profile(player)
  local p = storage.players[player.index]
  if not p then p = {}; storage.players[player.index] = p end
  return p
end

local function start_position(inst, surface)
  local pos = Materialize.world(inst, inst.layout.start_tile[1], inst.layout.start_tile[2])
  return surface.find_non_colliding_position("character", pos, 16, 0.5) or pos
end

-- Teleports through the beam effect: the beam starts on the character and at the destination, the
-- player is moved when the effect's own figure appears (Fx.swap_ticks), hidden by the beam's flash.
-- An entity has no opacity, so the beam covers the switch. Without the effect the move is immediate.
local ARRIVE = "dungeon-arrive"

local function arrive_in(player, inst, surface, pos)
  if not player.teleport(pos, surface) then return false end
  if inst.state == "empty" then inst.state, inst.empty_since = "ready", nil end
  inst.members = inst.members or {}
  inst.members[player.index] = true
  player.print({ "bd.dungeon-entered", tostring(inst.lair_id), tostring(inst.run_n) })
  player.print({ "bd.dungeon-build-warning" })
  return true
end

--- Starts a beam teleport (or teleports now when the effect is off). Returns true when started.
local function transfer(player, kind, surface, pos, inst)
  local swap = Fx.swap_ticks(ARRIVE)
  if not swap then
    if kind == "in" then return arrive_in(player, inst, surface, pos) end
    return player.teleport(pos, surface)
  end
  Fx.play(ARRIVE, player.physical_surface, player.character or player.physical_position)
  Fx.play(ARRIVE, surface, pos)
  storage.transfers[player.index] = { at = game.tick + swap, kind = kind, from = player.physical_surface_index,
    surface_index = surface.index, x = pos.x, y = pos.y, inst = inst and inst.id }
  return true
end

function Instance.teleport_in(player, inst)
  local surface = Instance.surface(inst)
  if not surface then return false end
  Descent.close(player)
  if storage.transfers[player.index] then return false end
  return transfer(player, "in", surface, start_position(inst, surface), inst)
end

--- Pending beam teleports (on_nth_tick 1). A teleport is dropped when the player left, lost their
--- character or was moved meanwhile, or when its dungeon is gone.
function Instance.tick_transfers()
  if not next(storage.transfers) then return end
  for index, t in pairs(storage.transfers) do
    if game.tick >= t.at then
      storage.transfers[index] = nil
      local player = game.get_player(index)
      local surface = game.get_surface(t.surface_index)
      if player and player.connected and player.character and surface
        and player.physical_surface_index == t.from then
        local pos = surface.find_non_colliding_position("character", { t.x, t.y }, 16, 0.5) or { t.x, t.y }
        if t.kind == "in" then
          local inst = storage.instances[t.inst]
          if inst and inst.state ~= "deleting" then arrive_in(player, inst, surface, pos) end
        elseif player.teleport(pos, surface) then
          Satchel.secure(player)
        end
      elseif t.kind == "out" then
        -- the exit did not happen: keep where they would have gone as their return point
        local p = storage.players[index]
        if p and not p.return_point then p.return_point = { surface_index = t.surface_index, x = t.x, y = t.y } end
      end
    end
  end
end

--- Can this player go down? Returns true or false, locale key.
function Instance.can_enter(player, lair)
  if not lair or lair.state == "removed" then return false, "bd.dungeon-no-lair" end
  if lair.state == "cleared" or lair.state == "outpost" or lair.state == "purged" then return false, "bd.dungeon-cleared" end
  if player.controller_type ~= defines.controllers.character or not player.character then
    return false, "bd.dungeon-need-character"
  end
  if player.vehicle then return false, "bd.dungeon-in-vehicle" end
  if Instance.at_surface(player.physical_surface_index) then return false, "bd.dungeon-already-inside" end
  return true
end

--- The party of a descent: the player, then every other connected player with a character standing
--- within party_radius of the entrance who may go down too (M8).
function Instance.party(player, lair)
  local out = { player }
  local pos = lair.position
  for _, other in pairs(game.connected_players) do
    if other ~= player and other.physical_surface_index == lair.surface_index and Instance.can_enter(other, lair) then
      local q = other.physical_position
      if (q.x - pos.x) ^ 2 + (q.y - pos.y) ^ 2 <= hcfg.party_radius ^ 2 then out[#out + 1] = other end
    end
  end
  return out
end

--- opts = { pressures, solo }: the leader's Heat pressures; solo = the leader goes down alone.
function Instance.enter(player, lair, opts)
  opts = opts or {}
  local ok, why = Instance.can_enter(player, lair)
  if not ok then player.print({ why }); return nil end
  local party = opts.solo and { player } or Instance.party(player, lair)
  local pressures = opts.pressures
  if pressures == nil then
    local p = storage.players[player.index]
    pressures = p and p.pressures or {}
  end
  local inst, reason = Instance.create(lair, { positive = Rooms.deep_delver(player), pressures = pressures,
    party_n = #party })
  if inst then
    for i = 2, #party do Instance.enter(party[i], lair, { solo = true }) end
  end
  if not inst then
    player.print({ "bd.dungeon-limit", tostring(setting("bd-max-instances")) })
    return nil, reason
  end
  local pos = player.physical_position
  profile(player).return_point = { surface_index = player.physical_surface_index, x = pos.x, y = pos.y }
  if inst.state == "generating" then
    inst.waiting[player.index] = true
    Descent.open(player, Instance.progress(inst))
  else
    Instance.teleport_in(player, inst)
  end
  return inst
end

--- Where someone leaving `inst` goes: their return point, else the lair entrance, else the spawn.
local function exit_target(player, inst)
  local p = player and storage.players[player.index]
  local rp = (p and p.return_point) or (inst and inst.entrance)
  local surface = rp and game.get_surface(rp.surface_index) or game.surfaces[1]
  local target = rp and { x = rp.x, y = rp.y } or game.forces.player.get_spawn_position(surface)
  if p then p.return_point = nil end
  return surface.find_non_colliding_position("character", target, 32, 0.5) or target, surface
end

--- Sends a connected player back to their return point, or to the lair entrance.
function Instance.return_player(player, inst)
  local target, surface = exit_target(player, inst)
  storage.transfers[player.index] = nil -- an immediate move replaces a pending beam teleport
  if not player.teleport(target, surface) then return false end
  Satchel.secure(player)
  return true
end

--- A disconnected player's character leaves the world with them, and the engine puts them back on
--- another surface if theirs is deleted meanwhile. Teleporting an offline player would detach the
--- character, so they are only flagged here and brought to their return point once they are back
--- with their character (checked by tick_lifetime: the character is not attached yet when
--- on_player_joined_game fires).
local function flag_offline_members(inst)
  local n = 0
  for index in pairs(inst.members or {}) do
    local player = game.get_player(index)
    local p = storage.players[index]
    if player and not player.connected and p and p.return_point then
      p.return_point.after_rejoin = true
      n = n + 1
    end
  end
  return n
end

local function bring_back_rejoined(player)
  local p = storage.players[player.index]
  if not (p and p.return_point and p.return_point.after_rejoin and player.character) then return end
  if Instance.at_surface(player.physical_surface_index) then return end -- back in a dungeon still open
  p.return_point.after_rejoin = nil
  Instance.return_player(player, nil)
end

function Instance.exit(player)
  local inst = Instance.at_surface(player.physical_surface_index)
  if not inst then player.print({ "bd.dungeon-not-inside" }); return false end
  if storage.transfers[player.index] then return true end -- already on the way out
  if not player.character then return Instance.return_player(player, inst) end
  local target, surface = exit_target(player, inst)
  return transfer(player, "out", surface, target, inst)
end

-- Generation (on_nth_tick 1) -------------------------------------------------------------

local function finish(inst, surface)
  local portal = Materialize.world(inst, inst.layout.portal[1], inst.layout.portal[2])
  inst.portal = Portal.create(surface, portal)
  Caches.place(inst, surface)
  Echo.restore(inst, surface, start_position(inst, surface))
  inst.state, inst.phase = "ready", "done"
  inst.ready_tick = game.tick
  if inst.affix_set and inst.affix_set.collapsing then
    local m = lcfg.affixes.collapsing.minutes
    inst.collapse_tick = game.tick + math.floor(math.max(m.min, m.base + m.per_tier * inst.tier) * 3600)
  end
  inst.entities = nil
  local tick_count = game.tick - inst.created_tick
  storage.instance_stats.last_gen_ticks = tick_count
  Log.info("instance " .. inst.id .. " ready in " .. tick_count .. " ticks (" .. inst.layout.floor_count
    .. " floor tiles, " .. #inst.layout.rooms .. " rooms" .. (inst.layout.fallback and ", FALLBACK" or "") .. ")")
  for index in pairs(inst.waiting) do
    local player = game.get_player(index)
    if player and player.connected and player.character then Instance.teleport_in(player, inst)
    elseif player then Descent.close(player) end
  end
  inst.waiting = {}
end

local function step(inst)
  if inst.phase == "plan" then
    -- a step runs when it fits the budget, or alone when it is bigger than the whole budget
    local budget, spent = dcfg.gen_units_per_tick, 0
    while not Generate.done(inst.gen) do
      local cost = Generate.next_cost(inst.gen)
      if spent > 0 and spent + cost > budget then break end
      Generate.step(inst.gen, dcfg)
      spent = spent + cost
    end
    if Generate.done(inst.gen) then
      inst.layout = Generate.result(inst.gen)
      inst.digest = Generate.digest(inst.layout)
      inst.gen = nil
      Rooms.setup(inst)
      if inst.layout.fallback then Log.warn("instance " .. inst.id .. ": generation fell back to the safe plan") end
      inst.phase = "surface"
    end
  elseif inst.phase == "surface" then
    local surface = Materialize.create_surface(inst, inst.lair_id)
    storage.instance_by_surface[surface.index] = inst.id
    Spawn.prepare_surface(inst, surface)
    Rooms.prepare_surface(inst, surface)
    inst.phase = "chunks"
  elseif inst.phase == "chunks" then
    local surface = Instance.surface(inst)
    if Materialize.step_chunks(inst, surface, setting("bd-gen-chunks-per-tick")) then
      Materialize.plan_entities(inst)
      inst.phase = "entities"
    end
  elseif inst.phase == "entities" then
    local surface = Instance.surface(inst)
    if Materialize.step_entities(inst, surface, setting("bd-gen-entities-per-tick")) then
      inst.phase = "features"
    end
  elseif inst.phase == "features" then
    if Rooms.step_features(inst, Instance.surface(inst)) then
      Spawn.start_plan(inst)
      inst.phase = "population"
    end
  elseif inst.phase == "population" then
    if Spawn.step_plan(inst) then
      Rooms.population_done(inst)
      finish(inst, Instance.surface(inst))
    end
  end
end

--- One generating instance advances per tick (oldest first).
function Instance.tick_generation()
  local best
  for id, inst in pairs(storage.instances) do
    if inst.state == "generating" and (not best or id < best.id) then best = inst end
  end
  if not best then return end
  if best.surface_index and not Instance.surface(best) then
    storage.instances[best.id] = nil
    return
  end
  step(best)
  if best.state == "generating" and game.tick % 10 == 0 then
    local progress = Instance.progress(best)
    for index in pairs(best.waiting) do
      local player = game.get_player(index)
      if player and player.connected then Descent.update(player, progress) end
    end
  end
end

-- Death and respawn ----------------------------------------------------------------------

function Instance.on_pre_player_died(e)
  local player = game.get_player(e.player_index)
  local inst = player and Instance.at_surface(player.physical_surface_index)
  if inst then
    storage.transfers[player.index] = nil
    Echo.on_death(player, inst)
    storage.players[player.index] = storage.players[player.index] or {}
    storage.players[player.index].died_in = inst.id
  end
end

--- A player who died in a dungeon respawns at home (their return point, else the lair entrance).
function Instance.on_player_respawned(e)
  local player = game.get_player(e.player_index)
  if not player then return end
  local inst = Instance.at_surface(player.physical_surface_index)
  local p = storage.players[player.index]
  if inst or (p and p.died_in) then
    local target, surface = exit_target(player, inst or storage.instances[p.died_in])
    player.teleport(target, surface)
  end
  if p then p.died_in = nil end
end

-- Lifetime (on_nth_tick 60) --------------------------------------------------------------

function Instance.delete(inst)
  if inst.state == "deleting" then return end
  local surface = Instance.surface(inst)
  if surface then
    for _, player in pairs(game.connected_players) do
      if player.physical_surface_index == surface.index then Instance.return_player(player, inst) end
    end
    local offline = flag_offline_members(inst)
    if offline > 0 then Log.info("instance " .. inst.id .. ": " .. offline .. " offline player(s) will be brought back on rejoin") end
  end
  for index in pairs(inst.waiting or {}) do
    local player = game.get_player(index)
    if player then Descent.close(player) end
  end
  inst.state = "deleting"
  if surface then
    game.delete_surface(surface)
  else
    storage.instances[inst.id] = nil
  end
  Log.info("instance " .. inst.id .. " deleted")
end

function Instance.tick_lifetime()
  local ttl = setting("bd-instance-ttl-minutes") * 3600
  local inside = {}
  for _, player in pairs(game.connected_players) do
    local si = player.physical_surface_index
    inside[si] = (inside[si] or 0) + 1
    bring_back_rejoined(player)
  end
  local expired = {}
  for _, inst in pairs(storage.instances) do
    if inst.state == "ready" or inst.state == "empty" then
      if (inside[inst.surface_index] or 0) > 0 then
        inst.state, inst.empty_since = "ready", nil
      elseif inst.state == "ready" then
        inst.state, inst.empty_since = "empty", game.tick
      elseif game.tick - inst.empty_since >= ttl then
        expired[#expired + 1] = inst
      end
    end
  end
  -- lair affix collapsing: warnings, then everyone out and the instance deleted
  for _, inst in pairs(storage.instances) do
    if inst.collapse_tick and (inst.state == "ready" or inst.state == "empty") then
      local left = math.ceil((inst.collapse_tick - game.tick) / 60)
      if left <= 0 then
        expired[#expired + 1] = inst
      else
        for _, w in ipairs(lcfg.affixes.collapsing.warn) do
          if left == w then
            for _, player in pairs(game.connected_players) do
              if player.physical_surface_index == inst.surface_index then
                player.print({ "bd.affix-collapse-warn", w })
                Sound.player(player, "collapse_rumble")
              end
            end
          end
        end
      end
    end
  end
  table.sort(expired, function(a, b) return a.id < b.id end)
  for _, inst in ipairs(expired) do Instance.delete(inst) end
  Sound.tick_ambient(function(si)
    local inst = Instance.at_surface(si)
    return inst and OPEN[inst.state] and inst.theme or nil
  end)
end

function Instance.on_surface_deleted(e)
  local id = storage.instance_by_surface[e.surface_index]
  if not id then return end
  storage.instance_by_surface[e.surface_index] = nil
  storage.instances[id] = nil
  storage.instance_stats.deleted = storage.instance_stats.deleted + 1
end

return Instance
