-- Room archetypes and lair affixes at runtime (M6a): assignment once the plan is known, features
-- materialized one room per tick (phase "features"), then the live mechanics (sealed swarm halls,
-- acid fords, vents, rest nests, ore waves, merchants, wrecks...) and the affix hooks.
-- inst.archetypes = { [room id] = archetype }, inst.affixes = { ids }, inst.affix_set = { id = true },
-- inst.rooms_rt = { [room id] = { vents, slows, doors, wave_tick, sealed_tick } }, inst.secret_cells,
-- inst.feat_i (next room to materialize), inst.paradise = { [player index] = true }.
local hash = require("scripts.core.hash")
local Rng = require("scripts.core.rng")
local Log = require("scripts.core.log")
local rcfg = require("prototypes.config.rooms")
local lcfg = require("prototypes.config.lair_affixes")
local pcfg = require("prototypes.config.population")
local A = require("scripts.dungeon.gen.archetypes")
local LA = require("scripts.dungeon.gen.lair_affixes")
local Population = require("scripts.dungeon.gen.population")
local Materialize = require("scripts.dungeon.materialize")
local Spawn = require("scripts.dungeon.spawn")
local Abilities = require("scripts.rpg.abilities")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local hcfg = require("prototypes.config.heat")
local acfg = require("prototypes.config.adaptation")
local Heat = require("scripts.meta.heat")
local Codex = require("scripts.meta.codex")
local Adapt = require("scripts.meta.adapt")

local Rooms = {}

-- Extension points for the key room and the boss (scripts/dungeon/keyroom.lua, boss.lua):
-- materialize(inst, surface, room, arch), tick(inst, surface, phase), died(inst, entity, e), activate(inst, id).
Rooms.hooks = { materialize = {}, tick = {}, died = {}, activate = {} }
local function run(list, ...) for _, f in ipairs(list) do f(...) end end

local K = 4096

local function inst_of(surface_index)
  local id = storage.instance_by_surface[surface_index]
  local inst = id and storage.instances[id]
  if inst and inst.state ~= "deleting" then return inst end
end
Rooms.inst_of = inst_of

local function has(inst, id) return inst.affix_set and inst.affix_set[id] end
Rooms.has = has

local function masked(player)
  local p = storage.players[player.index]
  return p and p.abilities and Abilities.active(p.abilities, "mask", game.tick)
end
Rooms.masked = masked

local function tier_value(t, tier) return t.base + t.per_tier * tier end

-- Lair affixes of a run (also used by the lair preview for the next run) -------------------------

function Rooms.affix_seed(lair, run_n) return hash.combine(lair.seed, "affixes", run_n) end

function Rooms.roll_affixes(lair, run_n, tier, positive)
  local dev = storage.dev and storage.dev.affixes
  local out = LA.roll(lcfg, { seed = Rooms.affix_seed(lair, run_n), tier = tier, force = dev, positive = positive })
  if not Rooms.adaptation_on() then
    for i = #out, 1, -1 do if out[i] == "mirror" then table.remove(out, i) end end
  end
  return out
end

--- Extra positive lair affixes a player brings (Deep Delver keystone).
function Rooms.deep_delver(player)
  local p = player and Profile.peek(player.index)
  return (p and Apply.stats(p).flags.deep_delver) and lcfg.deep_delver or 0
end

--- Generation parameters changed by the affixes (wide_tunnels).
function Rooms.gen_params(inst, params)
  if has(inst, "wide_tunnels") then
    local w = lcfg.affixes.wide_tunnels.width
    params.corridor = { width_min = w[1], width_max = w[2] }
  end
  return params
end

--- Lair affixes, Heat pressures, party size and hive adaptation of a new instance.
--- opts = { pressures = { id }, party_n }.
function Rooms.init(inst, lair, positive, opts)
  opts = opts or {}
  local rolled = Rooms.roll_affixes(lair, inst.run_n, inst.tier, positive)
  inst.pressures = Heat.clean(hcfg, opts.pressures)
  inst.heat = Heat.total(hcfg, inst.pressures)
  inst.affixes = Heat.affixes(hcfg, lcfg, rolled, inst.pressures)
  inst.affix_set = LA.set(inst.affixes)
  local r, x = LA.mults(lcfg, inst.affixes)
  local hr, hx, il = Heat.mults(hcfg, inst.heat)
  inst.reward_mult, inst.xp_mult, inst.ilvl_bonus = r * hr, x * hx, il
  inst.party_n = math.max(1, opts.party_n or 1)
  inst.budget_mult = Heat.value(hcfg, inst.pressures, "swarm", "budget", 1) * Codex.party(hcfg.party_scale, inst.party_n)
  inst.elite_mult = Heat.value(hcfg, inst.pressures, "elites", "elite_mult", 1)
  inst.satchel_mult = Heat.value(hcfg, inst.pressures, "small_satchel", "satchel_mult", 1)
  inst.exclude = Heat.has(hcfg, inst.pressures, "no_shrine") and { shrine = true } or nil
  inst.boss_enraged = Heat.has(hcfg, inst.pressures, "boss_enraged") or nil
  if Rooms.adaptation_on() then
    inst.adapt = Adapt.pick(acfg, storage.hive.adaptation, inst.affix_set.mirror)
  end
end

function Rooms.adaptation_on() return settings.startup["bd-enable-adaptation"].value == true end

local function p_of(inst)
  return { seed = inst.run_seed, tier = inst.tier, theme = inst.theme, affixes = inst.affix_set,
           force = storage.dev and storage.dev.archetypes, rich_weight = lcfg.affixes.rich_veins.ore_weight,
           rich_amount = lcfg.affixes.rich_veins.amount, exclude = inst.exclude }
end

--- Once the plan is known: archetypes, bounty / hoarder rooms.
function Rooms.setup(inst)
  local layout = inst.layout
  inst.archetypes = A.assign(layout, p_of(inst), rcfg)
  inst.rooms_rt, inst.secret_cells, inst.feat_i, inst.paradise = {}, {}, 1, {}
  local generic = {}
  for _, room in ipairs(layout.rooms) do
    if room.role == "generic" or room.role == "key" then generic[#generic + 1] = room.id end
  end
  local rng = Rng.new(hash.combine(inst.run_seed, "affix-rooms"))
  if has(inst, "bounty") and #generic > 0 then inst.bounty_room = generic[rng:int(1, #generic)] end
  if has(inst, "hoarder") and #generic > 0 then inst.hoarder_room = generic[rng:int(1, #generic)] end
end

--- Population context of a room (Spawn.step_plan).
function Rooms.plan_ctx(inst, room, ctx)
  ctx.rcfg, ctx.lcfg, ctx.archetypes, ctx.affixes = rcfg, lcfg, inst.archetypes, inst.affix_set or {}
  ctx.bounty_room, ctx.hoarder_room = inst.bounty_room, inst.hoarder_room
  ctx.budget_mult, ctx.elite_mult = inst.budget_mult, inst.elite_mult
  ctx.blocked, ctx.trapped = nil, nil
  local c = inst.feat_cache and inst.feat_cache[room.id]
  if c then ctx.blocked, ctx.trapped = c.blocked, c.trapped end
  return ctx
end

-- Surface ---------------------------------------------------------------------------------------

function Rooms.prepare_surface(inst, surface)
  if has(inst, "darkness") then
    local a = lcfg.affixes.darkness
    surface.daytime = a.daytime
    surface.min_brightness = a.min_brightness
  end
end

-- Features (phase "features", one room per tick) -------------------------------------------------

local function tiles_of(inst, keys, name, out)
  for _, k in ipairs(keys) do
    local y = math.floor(k / K)
    local x = k - y * K
    local w = Materialize.world(inst, x, y)
    out[#out + 1] = { name = name, position = { math.floor(w.x), math.floor(w.y) } }
  end
  return out
end

local function place(surface, inst, name, x, y, extra)
  local t = { name = name, position = Materialize.world(inst, x, y), force = "neutral" }
  for k, v in pairs(extra or {}) do t[k] = v end
  return surface.create_entity(t)
end

--- Extension of a row to the cave edge (A.row_extension), a rock entity on a tile stopping it.
local function extension(surface, inst, row)
  return A.row_extension(inst.layout, row, rcfg.door.edge_max, function(x, y)
    local p = Materialize.world(inst, x, y)
    return surface.count_entities_filtered({ area = { { p.x - 0.4, p.y - 0.4 }, { p.x + 0.4, p.y + 0.4 } },
                                             type = "simple-entity", limit = 1 }) > 0
  end)
end

--- Secret walls of a room: chitin walls across each corridor, carried to the cave edge.
local function place_secret_walls(surface, inst, room_id)
  for _, d in ipairs(A.door_rows(inst.layout, room_id, rcfg.wall.inset)) do
    for _, t in ipairs(d.tiles) do place(surface, inst, rcfg.archetypes.secret.wall, t[1], t[2]) end
    for _, t in ipairs(extension(surface, inst, d.tiles)) do place(surface, inst, rcfg.archetypes.secret.wall, t[1], t[2]) end
  end
end

local function market_offers(inst, room, surface, entity)
  local list = {}
  for _, o in ipairs(rcfg.market) do
    if inst.tier >= (o.min_tier or 1) and prototypes.item[o.item] then list[#list + 1] = o end
  end
  local rng = Rng.new(hash.combine(inst.run_seed, "market", room.id))
  for _ = 1, math.min(rcfg.archetypes.merchant.offers, #list) do
    local o = table.remove(list, rng:int(1, #list))
    local price = math.max(1, math.floor(o.price * (1 + rcfg.market_per_tier * inst.tier) + 0.5))
    entity.add_market_item({ price = { { name = rcfg.coins.item, count = price } },
      offer = { type = "give-item", item = o.item, count = o.count } })
  end
end

local TILES_PER_TICK = 400

--- Stage 1: the pure features, kept for the next stages and the population (blocked tiles, trapped).
local function compute(inst, room)
  local arch = inst.archetypes[room.id]
  local f = A.features(inst.layout, room, arch, p_of(inst), rcfg, lcfg)
  local tiles = {}
  if f.deep then
    tiles_of(inst, f.deep, rcfg.archetypes.acid_lake.deep, tiles)
    tiles_of(inst, f.ford, rcfg.archetypes.acid_lake.ford, tiles)
  end
  if f.puddles and arch ~= "acid_lake" then tiles_of(inst, f.puddles, lcfg.affixes.flooded.tile, tiles) end
  f.deep, f.ford, f.puddles = nil, nil, nil
  inst.feat_cache = inst.feat_cache or {}
  if next(f.blocked) or f.trapped then inst.feat_cache[room.id] = { blocked = f.blocked, trapped = f.trapped } end
  f.blocked = nil
  return { f = f, tiles = tiles, ti = 1 }
end

--- Stage 2: tiles, TILES_PER_TICK at a time. Returns true when done.
local function lay_tiles(surface, cur)
  local n = #cur.tiles
  if cur.ti > n then return true end
  local last = math.min(n, cur.ti + TILES_PER_TICK - 1)
  local part = {}
  for i = cur.ti, last do part[#part + 1] = cur.tiles[i] end
  surface.set_tiles(part, true, true, true, false)
  cur.ti = last + 1
  return cur.ti > n
end

--- Stage 3: entities and live state.
local function materialize(inst, surface, room, f)
  local arch = inst.archetypes[room.id]
  local rt = {}
  inst.rooms_rt[room.id] = rt
  for _, m in ipairs(f.mines or {}) do
    place(surface, inst, rcfg.archetypes.gauntlet.mine, m.x, m.y, { force = pcfg.force })
  end
  for _, c in ipairs(f.cover or {}) do
    local e = place(surface, inst, rcfg.archetypes.worm_pit.cover.name, c.x, c.y)
    if e then e.destructible = false end
  end
  for _, o in ipairs(f.ores or {}) do place(surface, inst, o.name, o.x, o.y, { amount = math.max(1, o.amount) }) end
  for _, w in ipairs(f.wells or {}) do place(surface, inst, w.name, w.x, w.y, { amount = w.amount }) end
  for _, w in ipairs(f.wrecks or {}) do
    local e = place(surface, inst, w.name, w.x, w.y)
    if e then
      for _, it in ipairs(w.loot) do e.insert({ name = it.name, count = it.count }) end
      storage.wrecks[e.unit_number] = { inst = inst.id }
    end
  end
  if f.walls and #f.walls > 0 then place_secret_walls(surface, inst, room.id) end
  if arch == "secret" then
    for _, c in ipairs(room.cells) do inst.secret_cells[c[1] .. ":" .. c[2]] = true end
  end
  for _, t in ipairs(f.trees or {}) do place(surface, inst, t.name, t.x, t.y) end
  if f.market then
    local e = place(surface, inst, rcfg.archetypes.merchant.entity, f.market.x, f.market.y)
    if e then
      e.destructible, e.minable_flag = false, false
      market_offers(inst, room, surface, e)
      rt.market = e
    end
  end
  if f.vents then
    rt.vents, rt.slows = {}, {}
    for _, v in ipairs(f.vents) do rt.vents[#rt.vents + 1] = Materialize.world(inst, v.x, v.y) end
    for _, s in ipairs(f.slows) do rt.slows[#rt.slows + 1] = Materialize.world(inst, s.x, s.y) end
  end
  if f.center then rt.ore_center = Materialize.world(inst, f.center.x, f.center.y) end
  run(Rooms.hooks.materialize, inst, surface, room, arch)
end

--- One stage of one room per tick (compute, tiles by batches, entities). Returns true when every room is done.
function Rooms.step_features(inst, surface)
  local room = inst.layout.rooms[inst.feat_i]
  if not room then return true end
  local cur = inst.feat_cur
  if not cur then
    inst.feat_cur = compute(inst, room)
    return false
  end
  if cur.ti <= #cur.tiles then
    lay_tiles(surface, cur)
    return false
  end
  materialize(inst, surface, room, cur.f)
  inst.feat_cur = nil
  inst.feat_i = inst.feat_i + 1
  return inst.layout.rooms[inst.feat_i] == nil
end

--- Population planned: the blocked tiles are no longer needed.
function Rooms.population_done(inst) inst.feat_cache = nil end

-- Swarm hall: doors and waves -------------------------------------------------------------------

--- Grid tile nearest to the room center on its floor: x, y, floor set { [y*4096+x] = true }.
function Rooms.room_center(inst, room)
  local C = inst.layout.cell
  local set = Population.floor(inst.layout, room)
  local cx = math.floor(room.x * C + room.size * C / 2)
  local cy = math.floor(room.y * C + room.size * C / 2)
  if set[cy * 4096 + cx] then return cx, cy, set end
  local best, bd
  for k in pairs(set) do
    local y = math.floor(k / 4096)
    local x = k - y * 4096
    local d = (x - cx) ^ 2 + (y - cy) ^ 2
    if not bd or d < bd or (d == bd and k < best) then best, bd = k, d end
  end
  local y = math.floor(best / 4096)
  return best - y * 4096, y, set
end

--- Hive doors on door rows (lists of {x, y} grid tiles): gates across the corridor, hive walls from the
--- row ends to the cave edge, all indestructible. Returns the entities.
function Rooms.place_doors(inst, rows)
  local surface = game.get_surface(inst.surface_index)
  local out = {}
  if not surface then return out end
  local function put(name, t, dir)
    local e = surface.create_entity({ name = name, position = Materialize.world(inst, t[1], t[2]), force = "neutral",
                                      direction = dir })
    if e then e.destructible, e.minable_flag = false, false; out[#out + 1] = e end
  end
  for _, row in ipairs(rows) do
    local _, lo, hi = extension(surface, inst, row)
    local gates, walls = A.door_line(row, lo, hi)
    local along_y = #row > 1 and row[1][1] == row[2][1]
    local dir = along_y and defines.direction.north or defines.direction.east
    for _, t in ipairs(gates) do put(rcfg.door.entity, t, dir) end
    for _, t in ipairs(walls) do put(rcfg.door.wall, t) end
  end
  return out
end


function Rooms.room_rows(inst, id)
  local rows = {}
  for _, d in ipairs(A.door_rows(inst.layout, id, rcfg.door.inset)) do rows[#rows + 1] = d.tiles end
  return rows
end

local function seal(inst, id)
  local rt = inst.rooms_rt[id]
  if not rt or rt.doors ~= nil then return end
  rt.doors, rt.sealed_tick = Rooms.place_doors(inst, Rooms.room_rows(inst, id)), game.tick
end
Rooms.seal = seal

function Rooms.unseal(inst, id)
  local rt = inst.rooms_rt and inst.rooms_rt[id]
  if not (rt and rt.doors) then return end
  for _, e in ipairs(rt.doors) do if e.valid then e.destroy() end end
  rt.doors = false -- sealed once per run
end

Spawn.hooks.activate = function(inst, id, r)
  if inst.archetypes and inst.archetypes[id] == "swarm_hall" then
    r.wave, r.wave_tick = 1, game.tick
    seal(inst, id)
  end
  if inst.archetypes then run(Rooms.hooks.activate, inst, id) end
end

Spawn.hooks.cleared = function(inst, id) Rooms.unseal(inst, id) end
Spawn.hooks.plan_ctx = function(inst, room, ctx) if inst.archetypes then Rooms.plan_ctx(inst, room, ctx) end end

--- Next wave when the current one is dead or after wave_gap; doors open after seal_max.
local function tick_waves(inst)
  local def = rcfg.archetypes.swarm_hall
  for id, r in pairs(inst.pop.rooms) do
    if r.wave and r.state == "active" then
      local s = r.plan.spawns[r.next]
      if r.waiting and s and (r.alive == 0 or game.tick - r.wave_tick >= def.wave_gap) then
        r.wave, r.wave_tick, r.waiting = r.wave + 1, game.tick, nil
        inst.pop.queue[#inst.pop.queue + 1] = id
      end
      local rt = inst.rooms_rt[id]
      if rt and rt.doors and inst.archetypes[id] == "swarm_hall" and game.tick - rt.sealed_tick >= def.seal_max then Rooms.unseal(inst, id) end
    end
  end
end

-- Live mechanics (on_nth_tick 30) --------------------------------------------------------------

local function players_in(inst)
  local out = {}
  for _, player in pairs(game.connected_players) do
    local c = player.character
    if c and c.valid and player.physical_surface_index == inst.surface_index then out[#out + 1] = player end
  end
  return out
end

local function units_near(surface, inst, roster_units, n, center, radius, target)
  for _ = 1, n do
    local e = roster_units[math.random(#roster_units)]
    local ang = math.random() * 2 * math.pi
    local p = surface.find_non_colliding_position(e.name, { center.x + math.cos(ang) * radius,
      center.y + math.sin(ang) * radius }, 8, 1)
    if p then
      local u = surface.create_entity({ name = e.name, position = p, force = pcfg.force })
      if u and target and target.valid then
        u.commandable.set_command({ type = defines.command.attack, target = target })
      end
    end
  end
end

local function roster_units(inst)
  if not inst.units_cache then
    local list = {}
    for _, e in ipairs(Population.roster(pcfg, inst.theme, inst.tier)) do
      if e.kind == "unit" then list[#list + 1] = { name = e.name } end
    end
    if #list == 0 then list[1] = { name = "small-biter" } end
    inst.units_cache = list
  end
  return inst.units_cache
end

local function damage(c, amount, kind)
  if amount > 0 and c.valid and c.destructible then c.damage(amount, pcfg.force, kind) end
end

local function tick_player(inst, surface, player, phase)
  local c = player.character
  local id = Spawn.room_at(inst, c.position)
  local arch = id and inst.archetypes[id]
  local rt = id and inst.rooms_rt[id]
  if arch == "acid_lake" then
    local def = rcfg.archetypes.acid_lake
    if surface.get_tile(c.position).name == def.ford
      and not Apply.stats(Profile.get(player.index)).flags.acid_immune then damage(c, tier_value(def.dps, inst.tier) * def.period / 60, "acid") end
  elseif arch == "rest_nest" and Spawn.room_state(inst, id) == "cleared" and phase % 60 == 0 then
    c.health = math.min(c.max_health, c.health + c.max_health * rcfg.archetypes.rest_nest.heal)
  elseif arch == "gauntlet" and rt and rt.slows then
    local s = rcfg.archetypes.gauntlet.slow
    for _, p in ipairs(rt.slows) do
      if (p.x - c.position.x) ^ 2 + (p.y - c.position.y) ^ 2 <= s.radius ^ 2 then
        surface.create_entity({ name = s.sticker, position = c.position, target = c })
        break
      end
    end
  elseif arch == "ore_vein" and rt and player.mining_state.mining then
    local w = rcfg.archetypes.ore_vein.wave
    if game.tick - (rt.ore_wave or -w.period) >= w.period then
      rt.ore_wave = game.tick
      units_near(surface, inst, roster_units(inst), w.units + math.floor(inst.tier / 2), c.position, w.radius, c)
    end
  end
  -- lair affixes
  if not id or inst.layout.rooms[id].role ~= "antechamber" then
    if has(inst, "acid_floor") and phase % lcfg.affixes.acid_floor.period == 0 then
      local a = lcfg.affixes.acid_floor
      local d = a.distance[1] + math.random() * (a.distance[2] - a.distance[1])
      local ang = math.random() * 2 * math.pi
      local name = a.splash[math.min(#a.splash, 1 + math.floor((inst.tier - 1) / 3))]
      surface.create_entity({ name = name, position = { c.position.x + math.cos(ang) * d, c.position.y + math.sin(ang) * d },
        force = pcfg.force })
    end
    if has(inst, "toxic_air") and phase % lcfg.affixes.toxic_air.period == 0 then
      local a = lcfg.affixes.toxic_air
      local resist = Apply.stats(Profile.get(player.index)).val.toxic_resist or 0
      damage(c, tier_value(a.dps, inst.tier) * a.period / 60 * math.max(0, 1 - resist), "poison")
    end
  end
  if has(inst, "engineers_paradise") and not inst.paradise[player.index] then
    inst.paradise[player.index] = true
    for _, it in ipairs(lcfg.affixes.engineers_paradise.parts) do
      player.insert({ name = it.item, count = math.random(it.count[1], it.count[2]) })
    end
    player.print({ "bd.affix-paradise-given" })
  end
end

local function tick_vents(inst, surface, phase)
  local v = rcfg.archetypes.gauntlet.vents
  if phase % v.period ~= 0 then return end
  local players = players_in(inst)
  for _, rt in pairs(inst.rooms_rt) do
    for _, p in ipairs(rt.vents or {}) do
      for _, pl in ipairs(players) do
        local c = pl.character.position
        if (p.x - c.x) ^ 2 + (p.y - c.y) ^ 2 <= v.range ^ 2 then
          for _ = 1, 3 do
            surface.create_entity({ name = v.flame, position = { p.x + (math.random() - 0.5) * v.radius * 2,
              p.y + (math.random() - 0.5) * v.radius * 2 }, force = pcfg.force })
          end
          break
        end
      end
    end
  end
end

local function tick_affixes(inst, surface, phase)
  if has(inst, "regenerating") and phase % lcfg.affixes.regenerating.period == 0 then
    local h = lcfg.affixes.regenerating.heal
    for _, u in ipairs(surface.find_entities_filtered({ force = pcfg.force, type = { "unit", "turret", "unit-spawner" } })) do
      if u.health and u.health < u.max_health then u.health = math.min(u.max_health, u.health + u.max_health * h) end
    end
  end
  if has(inst, "hunting") and phase % lcfg.affixes.hunting.period == 0 then
    local list = {}
    for _, p in ipairs(players_in(inst)) do if not masked(p) then list[#list + 1] = p end end
    if #list > 0 then
      local target = list[math.random(#list)]
      for _ = 1, lcfg.affixes.hunting.packs do
        units_near(surface, inst, roster_units(inst), 3 + math.floor(inst.tier / 2), target.character.position, 24,
          target.character)
      end
      target.print({ "bd.affix-hunting-pack" })
    end
  end
end

local PHASE = 30
function Rooms.tick()
  local phase = game.tick % 3600
  for _, inst in pairs(storage.instances) do
    if (inst.state == "ready" or inst.state == "empty") and inst.pop and inst.rooms_rt then
      local surface = game.get_surface(inst.surface_index)
      if surface then
        tick_waves(inst)
        for _, player in ipairs(players_in(inst)) do tick_player(inst, surface, player, phase) end
        tick_vents(inst, surface, phase)
        tick_affixes(inst, surface, phase)
        run(Rooms.hooks.tick, inst, surface, phase)
      end
    end
  end
end
Rooms.period = PHASE

-- Trapsense (on_nth_tick 60): mines and chitin walls drawn for the player within the talent radius ----

function Rooms.tick_trapsense()
  local ts = rcfg.trapsense
  for _, player in pairs(game.connected_players) do
    local c = player.character
    local p = c and Profile.peek(player.index)
    local r = p and Apply.stats(p).val.trapsense
    if r and r > 0 and inst_of(player.physical_surface_index) then
      local found = c.surface.find_entities_filtered({ position = c.position, radius = r,
        name = { rcfg.archetypes.gauntlet.mine, rcfg.archetypes.secret.wall }, limit = 60 })
      for _, e in ipairs(found) do
        local mine = e.name == rcfg.archetypes.gauntlet.mine
        rendering.draw_circle({ color = mine and ts.mine_color or ts.wall_color, radius = mine and 0.6 or 0.7,
          width = 3, target = e, surface = e.surface, players = { player }, time_to_live = ts.period + 5 })
      end
    end
  end
end

-- Events --------------------------------------------------------------------------------------

--- on_entity_died (units of the brood): volatile, echoing, bounty and hoarder rewards.
function Rooms.on_entity_died(e)
  local entity = e.entity
  if not (entity.valid and entity.force.name == pcfg.force) then return end
  local inst = inst_of(entity.surface_index)
  if not (inst and inst.affix_set) then return end
  run(Rooms.hooks.died, inst, entity, e)
  if not entity.valid then return end
  local surface, pos, name = entity.surface, entity.position, entity.name
  if has(inst, "volatile") and entity.type == "unit" then
    local a = lcfg.affixes.volatile
    surface.create_entity({ name = a.explosion, position = pos })
    for _, c in ipairs(surface.find_entities_filtered({ position = pos, radius = a.radius, type = "character" })) do
      damage(c, tier_value(a.damage, inst.tier), "explosion")
    end
  end
  local un = entity.unit_number
  local rec = un and storage.elites[un]
  if has(inst, "echoing") and entity.type == "unit" and not rec then
    if storage.echoed[un] then storage.echoed[un] = nil
    elseif math.random() < lcfg.affixes.echoing.chance then
      local p = surface.find_non_colliding_position(name, pos, 4, 0.5)
      local u = p and surface.create_entity({ name = name, position = p, force = pcfg.force })
      if u then storage.echoed[u.unit_number] = true end
    end
  end
  if rec and (rec.bounty or rec.affix == "hoarder") then
    local coins = rcfg.coins.per_tier * inst.tier * rcfg.coins.major_mult
    if rec.affix == "hoarder" then coins = coins * lcfg.affixes.hoarder.coins end
    for _, player in ipairs(players_in(inst)) do
      local n = player.insert({ name = rcfg.coins.item, count = coins })
      if n > 0 then player.print({ "bd.affix-bounty-paid", n }) end
    end
  end
end

--- on_entity_damaged (units): armored.
function Rooms.on_entity_damaged(e)
  local entity = e.entity
  if not (entity.valid and e.final_health > 0 and e.damage_type.name == "physical") then return end
  if entity.force.name ~= pcfg.force then return end
  local inst = inst_of(entity.surface_index)
  if inst and has(inst, "armored") then
    entity.health = math.min(entity.max_health, entity.health + e.final_damage_amount * lcfg.affixes.armored.physical)
  end
end

--- Spawn.create hook: swarming health, bounty label.
Spawn.hooks.created = function(inst, entity, s)
  if has(inst, "swarming") and entity.type == "unit" then
    entity.health = entity.max_health * lcfg.affixes.swarming.health
  end
  if s.bounty then
    local rec = storage.elites[entity.unit_number]
    if rec then rec.bounty = true end
    rendering.draw_text({ text = { "bd.affix-bounty-mark" }, surface = entity.surface,
      target = { entity = entity, offset = { 0, -3 } }, color = lcfg.affixes.bounty.color, scale = 1.2,
      alignment = "center" })
  end
end

--- Hoarder (flees) and blink (short teleport) elites. on_nth_tick 60.
function Rooms.tick_elites()
  local h, b = pcfg.elite.affixes.hoarder, pcfg.elite.affixes.blink
  for _, rec in pairs(storage.elites) do
    local u = rec.entity
    if u and u.valid and (rec.affix == "hoarder" or rec.affix == "blink") then
      if rec.affix == "blink" and game.tick % b.period < 60 then
        local ang = math.random() * 2 * math.pi
        local p = u.surface.find_non_colliding_position(u.name, { u.position.x + math.cos(ang) * b.distance,
          u.position.y + math.sin(ang) * b.distance }, 3, 0.5)
        if p then u.teleport(p) end
      elseif rec.affix == "hoarder" then
        local c = u.surface.find_nearest_enemy({ position = u.position, max_distance = h.flee, force = u.force })
        if c then
          local dx, dy = u.position.x - c.position.x, u.position.y - c.position.y
          local d = math.max(0.1, math.sqrt(dx * dx + dy * dy))
          u.commandable.set_command({ type = defines.command.go_to_location,
            destination = { u.position.x + dx / d * h.flee, u.position.y + dy / d * h.flee },
            distraction = defines.distraction.none, radius = 2 })
        end
      end
    end
  end
end

--- on_built_entity / on_robot_built_entity: no_construction.
function Rooms.on_built(e)
  local entity = e.entity
  if not entity.valid then return end
  local inst = inst_of(entity.surface_index)
  if not (inst and has(inst, "no_construction")) then return end
  local player = e.player_index and game.get_player(e.player_index)
  if entity.type ~= "entity-ghost" and player and player.mine_entity(entity, true) then
    player.print({ "bd.affix-no-construction" })
  elseif entity.valid then
    entity.destroy()
  end
end

--- on_pre_player_mined_item: wreck salvage bonus (Salvager / loot_mult), read from the wreck's own
--- inventory before it is mined (its contents do not go through the mining buffer).
function Rooms.on_pre_player_mined_item(e)
  local entity = e.entity
  local w = entity.valid and entity.unit_number and storage.wrecks[entity.unit_number]
  if not w then return end
  storage.wrecks[entity.unit_number] = nil
  local player = game.get_player(e.player_index)
  local bonus = Apply.stats(Profile.get(e.player_index)).val.loot_mult or 0
  local inv = entity.get_inventory(defines.inventory.chest)
  if not (player and inv) or bonus <= 0 then return end
  for _, it in ipairs(inv.get_contents()) do
    local extra = math.floor(it.count * bonus + 0.5)
    if extra > 0 then
      local got = player.insert({ name = it.name, quality = it.quality, count = extra })
      if got < extra then
        player.physical_surface.spill_item_stack({ position = player.physical_position,
          stack = { name = it.name, quality = it.quality, count = extra - got } })
      end
    end
  end
end

--- Coins of a cache (inserted in the main inventory: the merchant takes them from there).
function Rooms.cache_coins(player, inst, major)
  local n = rcfg.coins.per_tier * inst.tier * (major and rcfg.coins.major_mult or 1) * (inst.reward_mult or 1)
  n = math.floor(n + 0.5)
  if n > 0 then
    local got = player.insert({ name = rcfg.coins.item, count = n })
    if got < n then player.physical_surface.spill_item_stack({ position = player.physical_position,
      stack = { name = rcfg.coins.item, count = n - got } }) end
  end
  return n
end

--- Ammo cache contents (rest nest).
function Rooms.kind_loot(kind, inst, seed)
  local rng = Rng.new(hash.combine(seed, "kind", kind))
  local out = {}
  for _, it in ipairs(rcfg.cache_kinds[kind] or {}) do
    if inst.tier >= (it.min_tier or 1) and inst.tier <= (it.max_tier or 999) then
      out[#out + 1] = { name = it.item, count = rng:int(it.count[1], it.count[2]) }
    end
  end
  return out
end

--- Chunks hidden from the Cartographer (secret rooms).
function Rooms.hidden_cell(inst, cx, cy)
  return inst.secret_cells and inst.secret_cells[cx .. ":" .. cy]
end

function Rooms.describe(inst)
  local n = {}
  for _, a in pairs(inst.archetypes or {}) do n[a] = (n[a] or 0) + 1 end
  Log.info("instance " .. inst.id .. " affixes: " .. table.concat(inst.affixes or {}, ","))
  return n
end

return Rooms
