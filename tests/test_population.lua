local T = require("lib.t")
local cfg = require("prototypes.config.population")
local dcfg = require("prototypes.config.dungeon")
local Generate = require("scripts.dungeon.gen.generate")
local Population = require("scripts.dungeon.gen.population")

T.suite("population")

local THEMES = { "fungal_warren", "acid_wastes", "chitin_depths", "crashed_hulk", "ember_rift", "flooded_burrows" }
local layouts = {}
local function layout(seed, tier)
  local k = seed .. ":" .. tier
  if not layouts[k] then
    local st = Generate.start({ seed = seed, tier = tier, theme = THEMES[seed % 6 + 1] }, dcfg)
    while not Generate.done(st) do Generate.step(st, dcfg) end
    layouts[k] = Generate.result(st)
  end
  return layouts[k]
end
local function ctx(l, seed) return { seed = seed, tier = l.tier, theme = l.theme, cfg = cfg, dcfg = dcfg } end

T.it("room budget follows tier, depth and role", function()
  local r = { role = "generic", depth = 0 }
  T.eq(Population.room_budget(cfg, 1, r), cfg.budget.base)
  T.truthy(Population.room_budget(cfg, 5, r) > Population.room_budget(cfg, 4, r))
  T.truthy(Population.room_budget(cfg, 3, { role = "generic", depth = 4 }) > Population.room_budget(cfg, 3, r))
  T.eq(Population.room_budget(cfg, 7, { role = "antechamber", depth = 0 }), 0)
  T.truthy(Population.room_budget(cfg, 3, { role = "boss", depth = 0 }) > Population.room_budget(cfg, 3, r))
end)

T.it("plan is deterministic and changes with the population seed", function()
  local l = layout(11, 4)
  local a, b, c = Population.plan(l, ctx(l, 99)), Population.plan(l, ctx(l, 99)), Population.plan(l, ctx(l, 100))
  T.deep(a, b)
  local diff = false
  for id in pairs(a) do
    local sa, sc = a[id].spawns, c[id].spawns
    if #sa ~= #sc or (sa[1] and (sa[1].x ~= sc[1].x or sa[1].name ~= sc[1].name)) then diff = true end
  end
  T.truthy(diff, "another run seed should give another population")
end)

T.it("plans pass validation: budget within tolerance, floor only, empty antechamber", function()
  for seed = 1, 12 do
    for _, tier in ipairs({ 1, 3, 6, 10 }) do
      local l = layout(seed, tier)
      local plan = Population.plan(l, ctx(l, seed * 7))
      local ok, why = Population.validate(l, plan, ctx(l, seed * 7))
      T.truthy(ok, "seed " .. seed .. " tier " .. tier .. ": " .. tostring(why))
      T.eq(#plan[l.start].spawns, 0)
    end
  end
end)

T.it("validation rejects a spawn off the floor and a budget overrun", function()
  local l = layout(3, 3)
  local plan = Population.plan(l, ctx(l, 5))
  local room
  for id, p in pairs(plan) do if #p.spawns > 0 then room = id; break end end
  local s = plan[room].spawns[1]
  local x, y = s.x, s.y
  s.x, s.y = -50, -50
  T.truthy(not Population.validate(l, plan, ctx(l, 5)))
  s.x, s.y = x, y
  plan[room].spent = plan[room].budget * 1.5
  T.truthy(not Population.validate(l, plan, ctx(l, 5)))
end)

T.it("caches: one per treasure room and a major one in the boss room", function()
  for seed = 1, 8 do
    local l = layout(seed, 5)
    local plan = Population.plan(l, ctx(l, seed))
    for _, r in ipairs(l.rooms) do
      local caches = plan[r.id].caches
      if r.role == "treasure" then T.truthy(#caches >= 1, "treasure room without cache") end
      if r.role == "boss" then
        local major = false
        for _, c in ipairs(caches) do major = major or c.major end
        T.truthy(major, "boss room without major cache")
      end
      if r.role == "antechamber" then T.eq(#caches, 0) end
    end
  end
end)

T.it("cache ids are unique per layout", function()
  local l = layout(5, 8)
  local seen = {}
  for _, p in pairs(Population.plan(l, ctx(l, 3))) do
    for _, c in ipairs(p.caches) do T.truthy(not seen[c.id], "duplicate cache id " .. c.id); seen[c.id] = true end
  end
end)

T.it("elite rate follows elite_chance and elites carry an affix and a name", function()
  local n, e = 0, 0
  for seed = 1, 10 do
    local l = layout(seed, 10)
    for _, p in pairs(Population.plan(l, ctx(l, seed * 13))) do
      for _, s in ipairs(p.spawns) do
        if s.kind == "unit" or s.kind == "worm" then
          n = n + 1
          if s.elite then
            e = e + 1
            T.truthy(cfg.elite.affixes[s.affix], "unknown affix " .. tostring(s.affix))
            T.truthy(type(s.label) == "string" and #s.label >= 4, "elite without a name")
            T.eq(s.name, Population.elite_name(s.base))
          end
        end
      end
    end
  end
  local p = Population.elite_chance(cfg, 10)
  T.truthy(n > 200, "not enough spawns to measure: " .. n)
  T.truthy(math.abs(e / n - p) < 0.06, ("elite rate %.3f vs %.3f"):format(e / n, p))
end)

T.it("only tier-allowed roster entries spawn", function()
  local l = layout(4, 1)
  for _, p in pairs(Population.plan(l, ctx(l, 1))) do
    for _, s in ipairs(p.spawns) do
      T.truthy(s.base ~= "behemoth-biter" and s.base ~= "big-spitter", "tier 1 spawned " .. s.base)
    end
  end
end)

-- M6a: archetypes and lair affixes shape the plan -----------------------------------------
local rcfg = require("prototypes.config.rooms")
local lcfg = require("prototypes.config.lair_affixes")
local A = require("scripts.dungeon.gen.archetypes")

local function actx(l, seed, map, affixes, extra)
  local c = ctx(l, seed)
  c.rcfg, c.lcfg, c.archetypes, c.affixes = rcfg, lcfg, map, affixes or {}
  for k, v in pairs(extra or {}) do c[k] = v end
  return c
end

T.it("archetypes: hatchery spawners, rest nest empty with an ammo cache, swarm waves, blocked tiles", function()
  local hatcheries = 0
  for seed = 1, 25 do
    local l = layout(seed, 6)
    for _, arch in ipairs({ "hatchery", "swarm_hall", "acid_lake" }) do
      local m = A.assign(l, { seed = seed, tier = 6, theme = l.theme, affixes = {}, force = { generic = arch, key = arch, treasure = "rest_nest" } }, rcfg)
      local c = actx(l, seed, m)
      for _, room in ipairs(l.rooms) do
        local blocked
        if m[room.id] == "acid_lake" then blocked = A.features(l, room, "acid_lake", { seed = seed, tier = 6, theme = l.theme }, rcfg).blocked end
        c.blocked = blocked
        local plan = Population.plan_room(l, room, c)
        if m[room.id] == "hatchery" then
          local n = 0
          for _, s in ipairs(plan.spawns) do if s.kind == "spawner" then n = n + 1 end end
          T.truthy(n >= 2, "hatchery spawners " .. n)
          hatcheries = hatcheries + 1
          local plans = { [room.id] = plan }
          local ok, why = Population.validate({ rooms = { room }, cells = l.cells, cell = l.cell }, plans,
            { cfg = c.cfg, rcfg = rcfg, archetypes = m })
          T.truthy(ok, why)
        elseif m[room.id] == "rest_nest" then
          T.eq(#plan.spawns, 0)
          T.eq(#plan.caches, 1); T.eq(plan.caches[1].kind, "ammo")
        elseif m[room.id] == "swarm_hall" then
          local waves = {}
          for _, s in ipairs(plan.spawns) do waves[s.wave or 0] = true end
          T.truthy(waves[1] and not waves[0], "waves")
          for i = 2, #plan.spawns do T.truthy((plan.spawns[i].wave or 1) >= (plan.spawns[i - 1].wave or 1), "wave order") end
        elseif blocked then
          for _, s in ipairs(plan.spawns) do T.truthy(not blocked[s.y * 4096 + s.x], "spawn on deep water") end
        end
      end
    end
  end
  T.truthy(hatcheries >= 10, "hatcheries planned: " .. hatcheries)
end)

T.it("affixes: swarming raises the budget, bounty marks an elite, hoarder adds one", function()
  local l = layout(3, 7)
  local m = A.assign(l, { seed = 3, tier = 7, theme = l.theme, affixes = {} }, rcfg)
  local plain = Population.plan(l, actx(l, 3, m))
  local swarm = Population.plan(l, actx(l, 3, m, { swarming = true }))
  local a, b = 0, 0
  for id in pairs(plain) do a, b = a + plain[id].budget, b + swarm[id].budget end
  T.truthy(b > a * 1.3, "swarming budget")
  local target
  for _, room in ipairs(l.rooms) do if room.role == "generic" then target = room.id; break end end
  local bp = Population.plan_room(l, l.rooms[target], actx(l, 3, m, { bounty = true }, { bounty_room = target, hoarder_room = target }))
  local bounty, hoarder = 0, 0
  for _, s in ipairs(bp.spawns) do
    if s.bounty then bounty = bounty + 1; T.truthy(s.elite) end
    if s.affix == "hoarder" then hoarder = hoarder + 1 end
  end
  T.eq(bounty, 1); T.eq(hoarder, 1)
end)
