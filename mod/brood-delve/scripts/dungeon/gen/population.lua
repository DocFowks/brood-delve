-- Dungeon population plan (pure: no Factorio API). Input: a finished layout (gen/generate.lua) and
-- ctx = { seed (population seed), tier, theme, cfg (config.population), dcfg (config.dungeon) }, and for
-- M6a: rcfg (config.rooms), archetypes (room id -> archetype), lcfg (config.lair_affixes), affixes (set),
-- blocked (tiles to avoid in this room), trapped (treasure vault variant), bounty_room, hoarder_room.
-- Output per room id: { budget, spent, spawns = { {name, base, kind, x, y, elite?, affix?, label?} },
-- caches = { {id, x, y, major} } }. Coordinates are layout tiles (Materialize.world gives the position).
local Rng = require("scripts.core.rng")
local hash = require("scripts.core.hash")

local Population = {}

local SALT_ROOM = 0x5017

local function sorted_keys(t)
  local out = {}
  for k in pairs(t) do out[#out + 1] = k end
  table.sort(out)
  return out
end

function Population.elite_name(base) return "bd-" .. base .. "-elite" end

function Population.elite_chance(cfg, tier)
  local e = cfg.elite
  return math.min(e.chance_cap, e.chance_base + e.chance_per_tier * tier)
end

--- Integer threat budget of a room.
function Population.room_budget(cfg, tier, room)
  local role = cfg.roles[room.role] or cfg.roles.generic
  local b = cfg.budget.base * tier ^ cfg.budget.tier_exp * (1 + (room.depth or 0) * cfg.budget.per_depth) * role
  return math.floor(b + 0.5)
end

--- Roster entries allowed for (theme, tier), each with an effective weight `w` (stable order).
--- extra = { roster name = weight } added to the theme's rosters (lair affix corrupted_defenses).
function Population.roster(cfg, theme, tier, extra)
  local weights = cfg.themes[theme] or cfg.themes.chitin_depths
  if extra then
    local w = {}
    for k, v in pairs(weights) do w[k] = v end
    for k, v in pairs(extra) do w[k] = (w[k] or 0) + v end
    weights = w
  end
  local out = {}
  for _, rname in ipairs(sorted_keys(weights)) do
    for _, e in ipairs(cfg.rosters[rname]) do
      if tier >= e.min_tier and tier <= e.max_tier then
        out[#out + 1] = { name = e.name, cost = e.cost, kind = e.kind, pack = e.pack, ammo = e.ammo,
                          w = e.weight * weights[rname] }
      end
    end
  end
  return out
end

--- Floor tiles of a room: set[y * K + x] = true (layout tile coordinates), plus its bounds.
local K = 4096 -- > grid_max * cell
local function key(x, y) return y * K + x end

function Population.floor(layout, room)
  local C = layout.cell
  local set = {}
  for _, c in ipairs(room.cells) do
    local cell = layout.cells[c[1] .. ":" .. c[2]]
    if cell then
      local ox, oy = c[1] * C, c[2] * C
      for ly = 1, C do
        local runs = cell.rows[ly]
        for i = 1, #runs, 2 do
          for x = runs[i], runs[i + 1] do set[key(ox + x, oy + ly - 1)] = true end
        end
      end
    end
  end
  local x0, y0 = room.x * C, room.y * C
  return set, x0, y0, x0 + room.size * C - 1, y0 + room.size * C - 1
end

local function fits(set, x, y, f)
  for dy = -f, f do
    for dx = -f, f do
      if not set[key(x + dx, y + dy)] then return false end
    end
  end
  return true
end

local function far(statics, x, y, d)
  for _, s in ipairs(statics) do
    local need = math.max(d, s.d)
    if (s.x - x) ^ 2 + (s.y - y) ^ 2 < need * need then return false end
  end
  return true
end

local function elite_label(cfg, rng)
  local e = cfg.elite
  local n = rng:int(e.name_syllables[1], e.name_syllables[2])
  local s = ""
  for _ = 1, n do s = s .. rng:pick(e.syllables) end
  return s:sub(1, 1):upper() .. s:sub(2)
end

--- Preparation of a room plan (no randomness), one 32x32 cell per call: floor set and candidate tiles
--- (packed keys, away from the room border). Returns prep, done. The game calls it once per tick.
function Population.prepare(layout, room, cfg, prep)
  prep = prep or { set = {}, cand = {}, ci = 1 }
  local c = room.cells[prep.ci]
  if c then
    local C = layout.cell
    local clr = cfg.edge_clearance
    local x0, y0 = room.x * C + clr, room.y * C + clr
    local x1, y1 = (room.x + room.size) * C - 1 - clr, (room.y + room.size) * C - 1 - clr
    local set, cand = prep.set, prep.cand -- cand: drawn at random (a full shuffle costs too much rng)
    local cell = layout.cells[c[1] .. ":" .. c[2]]
    if cell then
      local ox, oy = c[1] * C, c[2] * C
      for ly = 1, C do
        local runs, y = cell.rows[ly], oy + ly - 1
        local inside_y = y >= y0 and y <= y1
        for i = 1, #runs, 2 do
          for x = ox + runs[i], ox + runs[i + 1] do
            local k = key(x, y)
            set[k] = true
            if inside_y and x >= x0 and x <= x1 then cand[#cand + 1] = k end
          end
        end
      end
    end
    prep.ci = prep.ci + 1
  end
  return prep, room.cells[prep.ci] == nil
end

--- Plans one room (prep from Population.prepare, computed here when nil).
--- Returns { budget, spent, spawns, caches }.
function Population.plan_room(layout, room, ctx, prep)
  local cfg, tier = ctx.cfg, ctx.tier
  local rng = Rng.new(hash.combine(ctx.seed, SALT_ROOM, room.id))
  local arch = ctx.rcfg and ctx.archetypes and ctx.rcfg.archetypes[ctx.archetypes[room.id] or ""] or {}
  local lair_affixes, lcfg = ctx.affixes or {}, ctx.lcfg
  local budget = Population.room_budget(cfg, tier, room) * (arch.budget or 1)
  if arch.trapped_chance then budget = budget * (ctx.trapped and arch.budget_trapped or arch.budget_guarded) end
  if lcfg and room.role ~= "antechamber" then
    for _, id in ipairs(sorted_keys(lair_affixes)) do
      if lcfg.affixes[id] and lcfg.affixes[id].budget then budget = budget * lcfg.affixes[id].budget end
    end
  end
  -- Heat pressure "swarm" and party size (M8): frozen per instance
  if room.role ~= "antechamber" then budget = budget * (ctx.budget_mult or 1) end
  local out = { budget = math.floor(budget + 0.5), spent = 0, spawns = {}, caches = {} }
  if room.role == "antechamber" then return out end
  if not prep then
    local done = false
    while not done do prep, done = Population.prepare(layout, room, cfg, prep) end
  end
  local set, cand = prep.set, prep.cand
  if ctx.blocked and next(ctx.blocked) then
    local s2, c2 = {}, {}
    for k in pairs(set) do if not ctx.blocked[k] then s2[k] = true end end
    for _, k in ipairs(cand) do if not ctx.blocked[k] then c2[#c2 + 1] = k end end
    set, cand = s2, c2
  end
  if #cand == 0 then return out end
  local statics = {}

  -- Units only need a floor tile; static spawns need their footprint and spacing (STATIC_TRIES at most).
  -- exhaustive = scan every candidate from a random start (archetype minimums), else static_tries draws
  local function spot(kind, exhaustive)
    local f = (arch.footprint or {})[kind] or cfg.footprint[kind] or 0
    local d = (arch.spacing or {})[kind] or cfg.spacing[kind] or 0
    local start, stride = exhaustive and rng:int(1, #cand) or 0, 7919
    local tries = exhaustive and #cand or (d > 0 and math.min(#cand, cfg.static_tries) or 1)
    for t = 1, tries do
      local k = exhaustive and cand[(start + t * stride) % #cand + 1] or cand[rng:int(1, #cand)]
      local y = math.floor(k / K)
      local x = k - y * K
      if d == 0 and f == 0 then return x, y end
      if fits(set, x, y, f) and far(statics, x, y, d) then
        statics[#statics + 1] = { x = x, y = y, d = d }
        return x, y
      end
    end
  end

  -- caches first: they never fail for lack of room once monsters are placed
  local n_caches, major, kind = 0, false, nil
  if arch.caches then n_caches, major, kind = arch.caches.n, arch.caches.major or false, arch.caches.kind
  elseif room.role == "treasure" then n_caches = cfg.caches.treasure
  elseif room.role == "boss" then n_caches, major = cfg.caches.boss, true
  elseif room.role == "generic" and rng:chance(cfg.caches.generic_chance) then n_caches = 1 end
  for i = 1, n_caches do
    local x, y = spot("turret")
    if x then out.caches[#out.caches + 1] = { id = "r" .. room.id .. "c" .. i, x = x, y = y, major = major, kind = kind } end
  end

  local extra_roster
  if lcfg and lair_affixes.corrupted_defenses and room.role == "generic" then
    local a = lcfg.affixes.corrupted_defenses
    extra_roster = { [a.roster] = a.roster_weight }
  end
  local roster = Population.roster(cfg, ctx.theme, tier, extra_roster)
  if arch.kinds then
    for _, e in ipairs(roster) do e.w = e.w * (arch.kinds[e.kind] or 1) end
  end
  local caps = cfg.caps
  if arch.caps then
    caps = {}
    for k, v in pairs(cfg.caps) do caps[k] = v end
    for k, v in pairs(arch.caps) do caps[k] = v end
  end
  local pe = math.min(1, Population.elite_chance(cfg, tier) * (ctx.elite_mult or 1))
  local affixes = sorted_keys(cfg.elite.affixes)
  local affix_list = {}
  for _, id in ipairs(affixes) do
    if cfg.elite.affixes[id].weight > 0 then affix_list[#affix_list + 1] = { id = id, w = cfg.elite.affixes[id].weight } end
  end
  local count, blocked = {}, {}
  local remaining = out.budget
  local R = cfg.pack_radius

  local function add(e, x, y)
    local s = { name = e.name, base = e.name, kind = e.kind, x = x, y = y, ammo = e.ammo }
    local cost = e.cost
    if (e.kind == "unit" or e.kind == "worm") and rng:chance(pe) and remaining >= e.cost * cfg.elite.cost_mult then
      s.elite, s.name = true, Population.elite_name(e.name)
      s.affix = rng:weighted(affix_list, "w").id
      s.label = elite_label(cfg, rng)
      cost = e.cost * cfg.elite.cost_mult
    end
    remaining = remaining - cost
    out.spent = out.spent + cost
    out.spawns[#out.spawns + 1] = s
  end

  -- archetype minimums (hatchery spawners) are bought first
  for _, k in ipairs(sorted_keys(arch.min_kind or {})) do
    for _ = 1, arch.min_kind[k] do
      local best
      for i, e in ipairs(roster) do
        if e.kind == k and e.cost <= remaining and (not best or e.cost < roster[best].cost) then best = i end
      end
      if not best then break end
      local x, y = spot(k, true)
      if not x then break end
      count[k] = (count[k] or 0) + 1
      add(roster[best], x, y)
    end
  end
  while true do
    local ok = {}
    for i, e in ipairs(roster) do
      local cap = caps[e.kind]
      if e.cost <= remaining and not blocked[i] and not (cap and (count[e.kind] or 0) >= cap) then
        ok[#ok + 1] = { i = i, w = e.w }
      end
    end
    if #ok == 0 then break end
    local i = rng:weighted(ok, "w").i
    local e = roster[i]
    if e.kind == "unit" then
      local cx, cy = spot("unit")
      if not cx then blocked[i] = true else
        local n = math.min(rng:int(e.pack[1], e.pack[2]), math.floor(remaining / e.cost))
        for _ = 1, n do
          local x, y = cx, cy
          for _ = 1, 6 do
            local tx, ty = cx + rng:int(-R, R), cy + rng:int(-R, R)
            if set[key(tx, ty)] then x, y = tx, ty; break end
          end
          if e.cost > remaining then break end
          add(e, x, y)
        end
      end
    else
      local x, y = spot(e.kind)
      if not x then blocked[i] = true else
        count[e.kind] = (count[e.kind] or 0) + 1
        add(e, x, y)
      end
    end
  end
  -- swarm waves: units split in order into `waves` groups; static spawns come with the first wave
  if arch.waves and #out.spawns > 0 then
    local units = 0
    for _, s in ipairs(out.spawns) do if s.kind == "unit" then units = units + 1 end end
    local i, per = 0, math.max(1, math.ceil(units / arch.waves))
    for _, s in ipairs(out.spawns) do
      if s.kind == "unit" then i = i + 1; s.wave = math.min(arch.waves, math.ceil(i / per)) else s.wave = 1 end
    end
    local ordered = {}
    for w = 1, arch.waves do
      for _, s in ipairs(out.spawns) do if s.wave == w then ordered[#ordered + 1] = s end end
    end
    out.spawns = ordered
  end
  -- lair affixes bounty / hoarder: one marked elite in the chosen room
  if ctx.bounty_room == room.id then
    local target
    for _, s in ipairs(out.spawns) do if s.elite then target = s; break end end
    if not target then
      for _, s in ipairs(out.spawns) do
        if s.kind == "unit" then
          target = s
          s.elite, s.name = true, Population.elite_name(s.base)
          s.affix = rng:weighted(affix_list, "w").id
          s.label = elite_label(cfg, rng)
          break
        end
      end
    end
    if target then target.bounty = true end
  end
  if ctx.hoarder_room == room.id then
    local cheapest
    for _, e in ipairs(roster) do
      if e.kind == "unit" and (not cheapest or e.cost < cheapest.cost) then cheapest = e end
    end
    local x, y = spot("unit")
    if cheapest and x then
      out.spawns[#out.spawns + 1] = { name = Population.elite_name(cheapest.name), base = cheapest.name, kind = "unit",
        x = x, y = y, elite = true, affix = "hoarder", label = elite_label(cfg, rng), wave = out.spawns[1] and out.spawns[1].wave }
    end
  end
  return out
end

--- Plans every room (tests, simulation). The game plans one room per tick with plan_room.
function Population.plan(layout, ctx)
  local plan = {}
  for _, room in ipairs(layout.rooms) do plan[room.id] = Population.plan_room(layout, room, ctx) end
  return plan
end

--- Checks a plan: budget within tolerance, every spawn and cache on floor (with its footprint), empty
--- antechamber. Returns true or false, reason.
function Population.validate(layout, plan, ctx)
  local cfg = ctx.cfg
  local tol = cfg.budget.tolerance
  for _, room in ipairs(layout.rooms) do
    local p = plan[room.id]
    if not p then return false, "room " .. room.id .. " not planned" end
    if room.role == "antechamber" and (#p.spawns > 0 or #p.caches > 0) then
      return false, "antechamber populated"
    end
    if p.spent > p.budget * (1 + tol) then return false, ("room %d over budget %d/%d"):format(room.id, p.spent, p.budget) end
    if p.budget > 0 and p.spent < p.budget * (1 - tol) then
      return false, ("room %d under budget %d/%d (%s)"):format(room.id, p.spent, p.budget, room.role)
    end
    local set = Population.floor(layout, room)
    local arch = ctx.rcfg and ctx.archetypes and ctx.rcfg.archetypes[ctx.archetypes[room.id] or ""] or {}
    for _, s in ipairs(p.spawns) do
      if not fits(set, s.x, s.y, (arch.footprint or {})[s.kind] or cfg.footprint[s.kind] or 0) then
        return false, ("room %d: %s off the floor at %d,%d"):format(room.id, s.name, s.x, s.y)
      end
    end
    for _, c in ipairs(p.caches) do
      if not fits(set, c.x, c.y, cfg.footprint.turret) then return false, "cache " .. c.id .. " off the floor" end
    end
  end
  return true
end

return Population
