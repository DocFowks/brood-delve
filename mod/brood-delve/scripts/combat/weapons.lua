-- Signature weapons W1 at runtime: the `script` trigger effects of the four weapons (Chimera rifle, Arc caster,
-- Shard gun, Chitin glaive). Rules are pure (scripts/combat/weapon_rules.lua); this module reads the world,
-- applies damage and draws. Damage goes through target.damage(..., cause = the shooter): RPG bonuses, elite
-- shields, boss effective health, hive adaptation and lair affixes then apply as for any other hit.
-- State: storage.weapons = { chimera = {[un] = state}, shards = {[un] = rec}, shatter_queue = {un...},
-- arcs = {[id] = chain}, next_arc = n, stats = {...} } (migration v14).
local cfg = require("prototypes.config.weapons")
local acfg = require("prototypes.config.adaptation")
local lcfg = require("prototypes.config.lair_affixes")
local R = require("scripts.combat.weapon_rules")
local Where = require("scripts.rpg.where")
local Spawn = require("scripts.dungeon.spawn")

local Weapons = {}
local C, A, H, G = cfg.chimera, cfg.arc, cfg.shard, cfg.glaive
local CAT = cfg.categories
local TARGET_TYPES = { "unit", "turret", "unit-spawner", "simple-entity-with-force" }

local WET = {}
for _, t in ipairs(A.wet_tiles) do WET[t] = true end

-- Helpers --------------------------------------------------------------------------------------

local function S() return storage.weapons end

local function stat(key, sub, n)
  local st = S().stats
  st[key] = st[key] or {}
  st[key][sub] = (st[key][sub] or 0) + (n or 1)
end

--- The character that fired: cause first, then a character source.
local function shooter_of(e)
  local c = e.cause_entity
  if c and c.valid then return c end
  local s = e.source_entity
  if s and s.valid and s.type == "character" then return s end
end

local function alive(e) return e and e.valid and e.health and e.health > 0 end

local function foe(shooter, e) return alive(e) and Where.hostile(shooter.force, e.force) end

local function dist(a, b) local dx, dy = a.x - b.x, a.y - b.y; return math.sqrt(dx * dx + dy * dy) end

local function hurt(target, base, shooter, cat, dtype)
  local amount = R.scaled(base, shooter.force.get_ammo_damage_modifier(cat))
  target.damage(amount, shooter.force, dtype, nil, shooter)
  return amount
end

local function play(key, surface, position)
  local s = cfg.event_sounds[key]
  local path = cfg.delivered.sounds[s.id] and ("bd-sfx-weapon-" .. s.id) or s.fallback
  if path then surface.play_sound({ path = path, position = position }) end
end

--- Hostile entities with health around a position, nearest first (ties: lowest unit number).
local function foes_around(shooter, surface, position, radius, skip)
  local out = {}
  for _, e in ipairs(surface.find_entities_filtered({ position = position, radius = radius, type = TARGET_TYPES })) do
    if e ~= skip and e.unit_number and foe(shooter, e) then
      out[#out + 1] = { un = e.unit_number, x = e.position.x, y = e.position.y, e = e, d = dist(position, e.position) }
    end
  end
  table.sort(out, function(a, b) if a.d ~= b.d then return a.d < b.d end return a.un < b.un end)
  return out
end

-- A. Chimera rifle -----------------------------------------------------------------------------

local resist_cache = {} -- prototype name -> resistances (derived from prototypes only: same on every peer)

local function resists_of(entity)
  local name = entity.name
  local r = resist_cache[name]
  if not r then
    r = {}
    for t, v in pairs(entity.prototype.resistances or {}) do r[t] = { decrease = v.decrease or 0, percent = v.percent or 0 } end
    resist_cache[name] = r
  end
  return r
end

local function chimera(e, shooter)
  local target = e.target_entity
  if not foe(shooter, target) then return end
  local inst = Where.dungeon(target.surface_index)
  local extra = inst and inst.affix_set and inst.affix_set.armored and { physical = lcfg.affixes.armored.physical } or nil
  local un = target.unit_number
  local states = S().chimera
  local st = un and states[un] or {}
  local dtype = R.chimera_pick(resists_of(target), st, game.tick, C, acfg.types, extra)
  if un then states[un] = st end
  local color = acfg.tints[dtype]
  rendering.draw_circle({ color = color, radius = 0.6, width = 3, filled = false, target = target,
    surface = target.surface, time_to_live = C.flash_ticks, draw_on_ground = false })
  hurt(target, C.base, shooter, CAT.chimera, dtype)
  stat("chimera", dtype)
end

-- B. Arc caster ---------------------------------------------------------------------------------

local function wet(entity)
  local surface, pos = entity.surface, entity.position
  if WET[surface.get_tile(pos.x, pos.y).name] then return true end
  for _, f in ipairs(surface.find_entities_filtered({ position = pos, radius = A.acid_radius, type = "fire" })) do
    if f.name:find(A.acid_fire_pattern) then return true end
  end
  return false
end

local function arc_strike(chain, target, from)
  local is_wet = wet(target)
  local base = R.arc_hit(chain.rule, is_wet, A)
  chain.hit[target.unit_number] = true
  target.surface.create_entity({ name = A.beam, position = from, source_position = from, target = target,
    duration = A.beam_ticks })
  local shooter = chain.shooter
  chain.last = { x = target.position.x, y = target.position.y }
  stat("arc", "hits")
  if is_wet then stat("arc", "wet_hits") end
  hurt(target, base, shooter, CAT.arc, A.damage_type)
end

local function arc(e, shooter)
  local target = e.target_entity
  if not (foe(shooter, target) and target.unit_number) then return end
  local s = S()
  local chain = { shooter = shooter, surface_index = target.surface_index, hit = {}, rule = R.arc_chain(A) }
  stat("arc", "chains")
  arc_strike(chain, target, shooter.position)
  if R.arc_more(chain.rule) then
    s.next_arc = s.next_arc + 1
    chain.next_tick = game.tick + A.jump_delay
    s.arcs[s.next_arc] = chain
  end
end

local function tick_arcs(tick)
  local arcs = S().arcs
  if next(arcs) == nil then return end
  for id, chain in pairs(arcs) do
    if chain.next_tick <= tick then
      local shooter = chain.shooter
      local nxt
      if shooter.valid and shooter.surface_index == chain.surface_index then
        local surface = game.surfaces[chain.surface_index]
        nxt = R.arc_next(chain.last, foes_around(shooter, surface, chain.last, A.jump_range), chain.hit, A.jump_range)
        if nxt then
          arc_strike(chain, nxt.e, chain.last)
          play("arc_jump", surface, chain.last)
        end
      end
      if nxt and R.arc_more(chain.rule) then chain.next_tick = tick + A.jump_delay else arcs[id] = nil end
    end
  end
end

-- D. Shard gun ----------------------------------------------------------------------------------

local function unmark(rec)
  if rec.render and rec.render.valid then rec.render.destroy() end
  if rec.icon and rec.icon.valid then rec.icon.destroy() end
  rec.render, rec.icon = nil, nil
end

-- stack marker: the delivered shard-stack sprite with the count, else a row of diamonds
local function marker(rec, entity)
  unmark(rec)
  local on = { entity = entity, offset = { 0, -1.6 } }
  if cfg.delivered.shard_stack then
    rec.icon = rendering.draw_sprite({ sprite = "bd-shard-stack", surface = entity.surface, x_scale = 0.5, y_scale = 0.5,
      target = { entity = entity, offset = { -0.35, -1.6 } }, time_to_live = H.ttl })
    rec.render = rendering.draw_text({ text = tostring(rec.n), surface = entity.surface,
      target = { entity = entity, offset = { 0.3, -2.0 } }, color = { 0.85, 0.85, 1 }, scale = 1.2, alignment = "center",
      time_to_live = H.ttl })
  else
    rec.render = rendering.draw_text({ text = string.rep("◆", rec.n), surface = entity.surface, target = on,
      color = { 0.75, 0.75, 1 }, scale = 1, alignment = "center", time_to_live = H.ttl })
  end
end

local function drop_shards(un)
  local s = S()
  local rec = s.shards[un]
  if not rec then return end
  unmark(rec)
  s.shards[un] = nil
  return rec
end

local function add_shard(target, shooter, tick)
  local s = S()
  local un = target.unit_number
  local rec, shatter = R.shard_add(s.shards[un], tick, H)
  rec.entity, rec.shooter = target, shooter
  s.shards[un] = rec
  stat("shard", "added")
  if shatter and not rec.queued then
    rec.queued = true
    s.shatter_queue[#s.shatter_queue + 1] = un
  else
    marker(rec, target)
  end
end

local function shard(e, shooter)
  local target = e.target_entity
  if not (foe(shooter, target) and target.unit_number) then return end
  add_shard(target, shooter, game.tick)
end

local function shatter(un, tick)
  local rec = drop_shards(un)
  if not rec then return end
  local target, shooter = rec.entity, rec.shooter
  if not (alive(target) and shooter.valid) then return end
  local surface, pos = target.surface, { x = target.position.x, y = target.position.y }
  local broken = Spawn.break_shield(un)
  if broken > 0 then stat("shard", "shields_broken") end
  stat("shard", "shatters")
  play("shard_shatter", surface, pos)
  hurt(target, R.shard_shatter_damage(rec.n, H), shooter, CAT.shard, H.damage_type)
  local spread = foes_around(shooter, surface, pos, H.spread.radius, target)
  for i = 1, math.min(H.spread.targets, #spread) do
    if alive(spread[i].e) then add_shard(spread[i].e, shooter, tick); stat("shard", "spread") end
  end
end

local function tick_shards(tick)
  local q = S().shatter_queue
  if #q == 0 then return end
  for _, un in ipairs(R.shard_budget(q, H.max_shatters_per_tick)) do shatter(un, tick) end
  stat("shard", "ticks_with_shatters")
end

--- on_entity_died: a target dying with shards bursts on the ground.
function Weapons.on_entity_died(e)
  local un = e.entity.unit_number
  local s = storage.weapons
  if not (un and s and s.shards[un]) then return end
  local rec = drop_shards(un)
  local base = R.shard_death_damage(rec.n, H)
  local shooter = rec.shooter
  if base <= 0 or not shooter.valid then return end
  local surface, pos = e.entity.surface, e.entity.position
  stat("shard", "death_bursts")
  for _, f in ipairs(foes_around(shooter, surface, pos, H.death.radius, e.entity)) do
    if alive(f.e) then hurt(f.e, base, shooter, CAT.shard, H.damage_type) end
  end
end
Weapons.died_filters = { { filter = "type", type = "unit" }, { filter = "type", type = "turret" },
                         { filter = "type", type = "unit-spawner" } }

-- G. Chitin glaive ------------------------------------------------------------------------------

local function landing(e)
  return e.target_position or e.source_position or (e.source_entity and e.source_entity.valid and e.source_entity.position)
end

--- A flight of the glaive: hits every foe near its computed position once (scripted, see config).
local function fly(shooter, surface_index, from, to, speed, len, damage, kind)
  local s = S()
  s.glaives = s.glaives or {}
  s.next_glaive = (s.next_glaive or 0) + 1
  local f = R.glaive_flight(from, to, speed, len, game.tick)
  f.shooter, f.surface_index, f.damage, f.hit, f.kind = shooter, surface_index, damage, {}, kind
  s.glaives[s.next_glaive] = f
end

local function glaive_throw(e, shooter)
  local from, to = e.source_position or shooter.position, e.target_position
  -- a gun's source effect gets the shooter's own position as target: aim with the shooting state instead
  if not to or dist(from, to) < 0.1 then
    local aim = shooter.shooting_state and shooter.shooting_state.position
    if not aim then return end
    to = aim
  end
  stat("glaive", "throws")
  fly(shooter, e.surface_index, from, to, G.out_speed, G.range, G.out_damage, "out")
end

local function tick_glaives(tick)
  local flights = S().glaives
  if not flights or next(flights) == nil then return end
  for id, f in pairs(flights) do
    local pos, done = R.glaive_at(f, tick)
    local shooter = f.shooter
    if shooter.valid then
      local surface = game.surfaces[f.surface_index]
      for _, c in ipairs(foes_around(shooter, surface, pos, G.hit_radius)) do
        if not f.hit[c.un] and alive(c.e) then
          f.hit[c.un] = true
          stat("glaive", f.kind .. "_hits")
          hurt(c.e, f.damage, shooter, CAT.glaive, "physical")
        end
      end
    end
    if done or not shooter.valid then flights[id] = nil end
  end
end

local function glaive_turn(e, shooter)
  local pos = landing(e)
  if not (pos and shooter.type == "character" and shooter.surface_index == e.surface_index) then
    stat("glaive", "lost"); return
  end
  local to = shooter.position
  local d = dist(pos, to)
  stat("glaive", "turns")
  S().stats.glaive.last_turn = d
  game.surfaces[e.surface_index].create_entity({ name = G.back_projectile, position = pos, source = shooter, cause = shooter,
    force = shooter.force, target = { x = to.x, y = to.y }, speed = G.back_speed, max_range = d + G.back_overshoot })
  fly(shooter, e.surface_index, pos, to, G.back_speed, d + G.back_overshoot, G.back_damage, "back")
end

local function glaive_catch(e, shooter)
  local pos = landing(e)
  local g = S().stats
  g.glaive = g.glaive or {}
  g.glaive.last_landing = pos and dist(pos, shooter.position) or -1
  if not (pos and shooter.type == "character" and shooter.surface_index == e.surface_index
          and R.glaive_catch(dist(pos, shooter.position), G)) then
    stat("glaive", "lost"); return
  end
  local item = { name = G.ammo, count = 1 }
  local inserted = shooter.get_inventory(defines.inventory.character_ammo).insert(item)
  if inserted == 0 then inserted = shooter.get_inventory(defines.inventory.character_main).insert(item) end
  if inserted > 0 then
    stat("glaive", "caught")
    play("glaive_catch", shooter.surface, shooter.position)
  else
    stat("glaive", "lost")
  end
end

-- Dispatch --------------------------------------------------------------------------------------

local HANDLERS = {
  [C.effect] = chimera, [A.effect] = arc, [H.effect] = shard,
  [G.throw_effect] = glaive_throw, [G.turn_effect] = glaive_turn, [G.catch_effect] = glaive_catch,
}

function Weapons.on_script_trigger_effect(e)
  local handler = HANDLERS[e.effect_id]
  if not handler or not storage.weapons then return end
  local shooter = shooter_of(e)
  if not shooter then
    if e.effect_id == G.turn_effect or e.effect_id == G.catch_effect then stat("glaive", "lost") end
    -- (throw without a shooter: nothing to fly)
    return
  end
  handler(e, shooter)
end

--- on_nth_tick 1: arc jumps and queued shatters (returns at once when both are empty).
function Weapons.tick(e)
  if not storage.weapons then return end
  tick_arcs(e.tick)
  tick_shards(e.tick)
  tick_glaives(e.tick)
end

--- on_nth_tick cleanup_period: drops stale per-target state.
Weapons.cleanup_period = 600
function Weapons.tick_cleanup(e)
  local s = storage.weapons
  if not s then return end
  for un, st in pairs(s.chimera) do
    if (st.last or 0) + C.state_ttl < e.tick then s.chimera[un] = nil end
  end
  for un, rec in pairs(s.shards) do
    if not rec.queued and (rec["until"] < e.tick or not rec.entity.valid) then drop_shards(un) end
  end
end

--- Test / dev hook: the dispatcher table (scripts/combat/commands.lua drives it with synthetic events).
Weapons.handlers = HANDLERS

return Weapons
