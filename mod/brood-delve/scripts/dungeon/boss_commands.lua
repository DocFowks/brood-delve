-- /bd-dev-m6b: key-room puzzles and bosses, for tools/factorio_rcon.py (admin, JSON replies).
--   boss <id> [mech1,mech2] | clear     boss forced for the next instances (dev override)
--   info <inst>                          puzzle and boss state
--   wire <inst> [wrong]                  constant combinator next to the lock, wired red, set to the code
--   dial <inst> [wrong]                  first player dials the current code (or a wrong one)
--   charge <inst> <fraction>             socket energy to a fraction of the need
--   wake <inst>                          wakes the boss
--   hp <inst> <fraction>                 boss health to a fraction
--   parts <inst> sacs|pylons             destroys the boss's egg sacs or shield pylons
--   goto <inst> lock|boss                first player next to the lock / the boss chamber center
local bcfg = require("prototypes.config.bosses")
local pcfg = require("prototypes.config.puzzles")
local Instance = require("scripts.dungeon.instance")
local Keyroom = require("scripts.dungeon.keyroom")
local Boss = require("scripts.dungeon.boss")

local BossCommands = {}

local function args(parameter)
  local out = {}
  for word in string.gmatch(parameter or "", "%S+") do out[#out + 1] = word end
  return out
end

local function valid_count(list)
  local n = 0
  for _, e in ipairs(list or {}) do if e.valid then n = n + 1 end end
  return n
end

local function info(inst)
  local out = { ok = true }
  local pz = inst.puzzle
  if pz then
    local doors = valid_count(pz.doors)
    out.puzzle = { kind = pz.kind, room = pz.room, stage = pz.stage, codes = pz.codes, solved = pz.solved,
      doors = doors, need = pz.need, energy = pz.kind == "socket" and pz.entity.valid and pz.entity.energy or nil,
      x = pz.entity.valid and pz.entity.position.x, y = pz.entity.valid and pz.entity.position.y }
  end
  local b = inst.boss
  if b then
    local e = b.entity
    out.boss = { id = b.id, mechs = b.mechs, state = b.state, room = b.room, x = b.x, y = b.y,
      hp = e and e.valid and e.health / e.max_health or 0, name = e and e.valid and e.name,
      ex = e and e.valid and e.position.x, ey = e and e.valid and e.position.y,
      invulnerable = b.fsm and b.fsm.invulnerable or false, enraged = b.enraged or false,
      sacs = valid_count(b.sacs), pylons = valid_count(b.pylons), satellites = valid_count(b.satellites),
      turrets = valid_count(b.turrets), doors = valid_count(b.doors), open = b.open or false }
  end
  return out
end

local function code_entry(pz, wrong)
  local entry = {}
  for _, s in ipairs(pz.codes[pz.stage]) do entry[s.signal] = s.value + (wrong and 1 or 0) end
  return entry
end

function BossCommands.register(cmds)
  cmds:register("bd-dev-m6b", function(ctx)
    local a = args(ctx.parameter)
    local sub = a[1]
    local reply = function(t) ctx.reply(helpers.table_to_json(t)) end
    storage.dev = storage.dev or {}
    if sub == "boss" then
      if a[2] == "clear" or not bcfg.bosses[a[2] or ""] then storage.dev.boss = nil
      else
        local mechs = {}
        for m in string.gmatch(a[3] or "", "[^,]+") do if bcfg.mechanics[m] then mechs[#mechs + 1] = m end end
        storage.dev.boss = { id = a[2], mechs = #mechs > 0 and mechs or nil }
      end
      reply({ boss = storage.dev.boss or false }); return
    end
    local inst = Instance.get(tonumber(a[2] or ""))
    if not (inst and inst.state ~= "generating") then reply({ ok = false, why = "no ready instance" }); return end
    local player = game.connected_players[1]
    local pz, b = inst.puzzle, inst.boss
    if sub == "info" then reply(info(inst))
    elseif sub == "wire" then
      if not (pz and pz.kind == "lock" and pz.entity.valid) then reply({ ok = false }); return end
      local lock = pz.entity
      if storage.dev.combinator and storage.dev.combinator.valid then storage.dev.combinator.destroy() end
      local pos = lock.surface.find_non_colliding_position(pcfg.lock.combinator, lock.position, 6, 1)
      local c = lock.surface.create_entity({ name = pcfg.lock.combinator, position = pos, force = "player" })
      storage.dev.combinator = c
      local section = c.get_or_create_control_behavior().get_section(1)
      local i = 1
      for name, v in pairs(code_entry(pz, a[3] == "wrong")) do
        section.set_slot(i, { value = { type = "virtual", name = name, quality = "normal" }, min = v })
        i = i + 1
      end
      local ok = lock.get_wire_connector(defines.wire_connector_id.circuit_red, true)
        .connect_to(c.get_wire_connector(defines.wire_connector_id.circuit_red, true))
      reply({ ok = ok, read = Keyroom.read_signals(lock) })
    elseif sub == "dial" then
      if not (pz and pz.kind == "lock" and player) then reply({ ok = false }); return end
      reply({ ok = true, right = Keyroom.try(player, inst, code_entry(pz, a[3] == "wrong")), stage = pz.stage,
        solved = pz.solved })
    elseif sub == "charge" then
      if not (pz and pz.kind == "socket" and pz.entity.valid) then reply({ ok = false }); return end
      pz.entity.energy = pz.need * (tonumber(a[3] or "") or 1)
      reply({ ok = true, energy = pz.entity.energy })
    elseif sub == "wake" then
      Boss.wake(inst)
      reply(info(inst))
    elseif sub == "hp" then
      local e = b and b.entity
      if not (e and e.valid) then reply({ ok = false }); return end
      e.health = e.max_health * (tonumber(a[3] or "") or 1)
      b.hp_known = e.health
      reply({ ok = true, hp = e.health / e.max_health })
    elseif sub == "parts" then
      if not b then reply({ ok = false }); return end
      for _, e in ipairs((a[3] == "sacs" and b.sacs) or b.pylons or {}) do if e.valid then e.die() end end
      reply(info(inst))
    elseif sub == "goto" then
      if not player then reply({ ok = false }); return end
      local pos = a[3] == "lock" and pz and pz.entity.position or (b and { x = b.x, y = b.y })
      if not pos then reply({ ok = false }); return end
      local s = game.get_surface(inst.surface_index)
      local p = s.find_non_colliding_position("character", { pos.x + 3, pos.y + 3 }, 12, 0.5)
      player.teleport(p, s)
      reply({ ok = true, x = p.x, y = p.y })
    else
      reply({ ok = false, why = "unknown subcommand" })
    end
  end)
end

return BossCommands
