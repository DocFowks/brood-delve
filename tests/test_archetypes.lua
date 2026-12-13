local T = require("lib.t")
local dcfg = require("prototypes.config.dungeon")
local rcfg = require("prototypes.config.rooms")
local Generate = require("scripts.dungeon.gen.generate")
local Population = require("scripts.dungeon.gen.population")
local A = require("scripts.dungeon.gen.archetypes")

T.suite("archetypes")

local THEMES = { "fungal_warren", "acid_wastes", "chitin_depths", "crashed_hulk", "ember_rift", "flooded_burrows" }
local cache = {}
local function layout(seed, tier, theme)
  local k = seed .. ":" .. tier .. ":" .. (theme or "")
  if not cache[k] then
    local st = Generate.start({ seed = seed, tier = tier, theme = theme or THEMES[seed % 6 + 1] }, dcfg)
    while not Generate.done(st) do Generate.step(st, dcfg) end
    cache[k] = Generate.result(st)
  end
  return cache[k]
end

local function p(l, seed, extra)
  local t = { seed = seed, tier = l.tier, theme = l.theme, affixes = {} }
  for k, v in pairs(extra or {}) do t[k] = v end
  return t
end

T.it("every room gets an allowed archetype; same seed, same map; constraints hold", function()
  local seen = {}
  for seed = 1, 120 do
    for _, tier in ipairs({ 1, 3, 6, 10 }) do
      local l = layout(seed, tier)
      local m = A.assign(l, p(l, seed * 7 + tier), rcfg)
      T.deep(m, A.assign(l, p(l, seed * 7 + tier), rcfg))
      local ok, why = A.validate(l, m, p(l, 0), rcfg)
      T.truthy(ok, why)
      local count, deg = {}, A.degrees(l)
      for _, room in ipairs(l.rooms) do
        local id = m[room.id]
        local def = rcfg.archetypes[id]
        T.truthy(def and def.roles[room.role], room.role .. " -> " .. tostring(id))
        T.truthy(tier >= (def.min_tier or 1), id .. " min tier")
        if def.crossing then T.truthy(deg[room.id] >= 2, id .. " crossing") end
        if def.convex then T.truthy(room.shape ~= "cave", id .. " convex") end
        if l.theme == "flooded_burrows" then T.truthy(id ~= "acid_lake") end
        count[id] = (count[id] or 0) + 1
        seen[id] = true
      end
      for id, n in pairs(count) do
        if rcfg.archetypes[id].max then T.truthy(n <= rcfg.archetypes[id].max, id .. " max") end
      end
      T.eq(count.boss_chamber, 1)
      T.eq(count.antechamber, 1)
    end
  end
  for id in pairs(rcfg.archetypes) do T.truthy(seen[id], "never drawn: " .. id) end
end)

T.it("other runs of the same map change the content", function()
  local l = layout(11, 6)
  local a, b = A.assign(l, p(l, 1), rcfg), A.assign(l, p(l, 2), rcfg)
  T.truthy(not T.deep_eq(a, b))
end)

T.it("forced archetypes (debug) apply wherever the constraints allow", function()
  for seed = 1, 30 do
    local l = layout(seed, 5, "acid_wastes")
    local m = A.assign(l, p(l, seed, { force = { generic = "worm_pit", treasure = "secret" } }), rcfg)
    for _, room in ipairs(l.rooms) do
      if room.role == "generic" then T.eq(m[room.id], "worm_pit") end
      if room.role == "treasure" then T.eq(m[room.id], "secret") end
    end
  end
end)

local function door_points(l, room)
  local out = {}
  for _, d in ipairs(A.door_rows(l, room.id)) do out[#out + 1] = d.point end
  return out
end

local K = 4096
local function connected(set, points)
  if #points < 2 then return true end
  local start = points[1][2] * K + points[1][1]
  if not set[start] then return false end
  local seen, q, i = { [start] = true }, { start }, 1
  while q[i] do
    local k = q[i]
    local y = math.floor(k / K)
    local x = k - y * K
    for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
      local n = (y + d[2]) * K + x + d[1]
      if set[n] and not seen[n] then seen[n] = true; q[#q + 1] = n end
    end
    i = i + 1
  end
  for _, pt in ipairs(points) do if not seen[pt[2] * K + pt[1]] then return false end end
  return true
end

T.it("acid lake: deep water blocks, the ford crosses, door points stay dry", function()
  local n = 0
  for seed = 1, 80 do
    local l = layout(seed, 6, "acid_wastes")
    local m = A.assign(l, p(l, seed, { force = { generic = "acid_lake", key = "acid_lake" } }), rcfg)
    for _, room in ipairs(l.rooms) do
      if m[room.id] == "acid_lake" then
        n = n + 1
        local f = A.features(l, room, "acid_lake", p(l, seed), rcfg)
        local floor = Population.floor(l, room)
        local deep, ford = {}, {}
        for _, k in ipairs(f.deep) do T.truthy(floor[k], "deep off the floor"); deep[k] = true end
        for _, k in ipairs(f.ford) do T.truthy(floor[k] and not deep[k], "ford"); ford[k] = true end
        T.truthy(#f.deep > 0 and #f.ford > 0, "lake and ford")
        local walk, dry = {}, {}
        for k in pairs(floor) do
          if not deep[k] then walk[k] = true end
          if not deep[k] and not ford[k] then dry[k] = true end
        end
        local pts = door_points(l, room)
        T.truthy(#pts >= 2)
        T.truthy(connected(walk, pts), "ford connects the doors")
        T.truthy(not connected(dry, pts), "the lake must be crossed")
        for k in pairs(f.blocked) do T.truthy(deep[k] or ford[k]) end
      end
    end
  end
  T.truthy(n >= 20, "acid lakes drawn: " .. n)
end)

T.it("gauntlet, worm pit, wrecks, ores, wells: on the floor, away from the doors, counts from config", function()
  for seed = 1, 40 do
    local l = layout(seed, 7, "ember_rift")
    for _, arch in ipairs({ "gauntlet", "worm_pit", "ore_vein", "ichor_well" }) do
      local m = A.assign(l, p(l, seed, { force = { generic = arch, key = arch } }), rcfg)
      for _, room in ipairs(l.rooms) do
        if m[room.id] == arch then
          local f = A.features(l, room, arch, p(l, seed), rcfg)
          local floor = Population.floor(l, room)
          local pts = door_points(l, room)
          local list = f.mines or f.cover or f.ores or f.wells
          T.truthy(list and #list > 0, arch .. " features")
          for _, e in ipairs(list) do
            T.truthy(floor[e.y * K + e.x], arch .. " off the floor")
            for _, pt in ipairs(pts) do
              T.truthy((pt[1] - e.x) ^ 2 + (pt[2] - e.y) ^ 2 >= 9, arch .. " on a door")
            end
          end
          if arch == "gauntlet" then
            local g = rcfg.archetypes.gauntlet.mines
            T.truthy(#f.mines <= math.min(g.max, g.base + g.per_tier * 7))
            T.truthy(#f.vents > 0 and #f.slows > 0)
          end
        end
      end
    end
  end
end)

T.it("secret room: a wall row closes each of its corridors", function()
  local n = 0
  for seed = 1, 60 do
    local l = layout(seed, 4)
    local m = A.assign(l, p(l, seed, { force = { treasure = "secret" } }), rcfg)
    for _, room in ipairs(l.rooms) do
      if m[room.id] == "secret" then
        n = n + 1
        local f = A.features(l, room, "secret", p(l, seed), rcfg)
        local rows = A.door_rows(l, room.id)
        local want = 0
        for _, d in ipairs(rows) do want = want + #d.tiles end
        T.eq(#f.walls, want)
      end
    end
  end
  T.truthy(n > 10)
end)

T.it("door rows reach the cave edge on both sides through floor or band tiles only", function()
  local rows, closed = 0, 0
  for seed = 1, 60 do
    local l = layout(seed, 1 + seed % 10)
    for _, room in ipairs(l.rooms) do
      for _, d in ipairs(A.door_rows(l, room.id, rcfg.door.inset)) do
        rows = rows + 1
        local ext = A.row_extension(l, d.tiles, rcfg.door.edge_max)
        for _, t in ipairs(ext) do T.truthy(A.tile_kind(l, t[1], t[2]) ~= "void") end
        local all = {}
        for _, t in ipairs(d.tiles) do all[#all + 1] = t end
        for _, t in ipairs(ext) do all[#all + 1] = t end
        -- both ends of the whole line touch the void
        local dx, dy = 1, 0
        if #d.tiles > 1 and d.tiles[1][1] == d.tiles[2][1] then dx, dy = 0, 1 end
        local lo, hi = math.huge, -math.huge
        for _, t in ipairs(all) do
          local v = t[1] * dx + t[2] * dy
          lo, hi = math.min(lo, v), math.max(hi, v)
        end
        local o = d.tiles[1][1] * dy + d.tiles[1][2] * dx
        local function at(v) return dx == 1 and A.tile_kind(l, v, o) or A.tile_kind(l, o, v) end
        T.eq(hi - lo + 1, #all) -- contiguous
        if at(lo - 1) == "void" and at(hi + 1) == "void" then closed = closed + 1 end
      end
    end
  end
  print(string.format("    door rows closed to the edge: %d / %d", closed, rows))
  T.truthy(rows > 100 and closed >= rows * 0.95)
end)

T.it("door lines are centered: as many walls on each side of the gates", function()
  local g1, w1 = A.door_line({ { 5, 0 }, { 6, 0 }, { 7, 0 } }, { { 4, 0 } }, { { 8, 0 }, { 9, 0 } })
  T.eq(#g1, 4); T.eq(#w1, 2); T.eq(w1[1][1], 4); T.eq(w1[2][1], 9)
  local lines, off = 0, 0
  for seed = 1, 60 do
    local l = layout(seed, 1 + seed % 10)
    for _, room in ipairs(l.rooms) do
      for _, d in ipairs(A.door_rows(l, room.id, rcfg.door.inset)) do
        local _, lo, hi = A.row_extension(l, d.tiles, rcfg.door.edge_max)
        local gates, walls = A.door_line(d.tiles, lo, hi)
        lines = lines + 1
        T.eq(#gates + #walls, #d.tiles + #lo + #hi)
        T.truthy(#gates >= #d.tiles)
        -- walls split evenly around the gates
        local key = function(t) return t[1] * 100000 + t[2] end
        local gk = {}
        for _, t in ipairs(gates) do gk[key(t)] = true end
        local before, seen_gate, after = 0, false, 0
        local line = {}
        for i = #lo, 1, -1 do line[#line + 1] = lo[i] end
        local dx = (#d.tiles > 1 and d.tiles[1][1] == d.tiles[2][1]) and 0 or 1
        local row = {}
        for _, t in ipairs(d.tiles) do row[#row + 1] = t end
        table.sort(row, function(a, b) return a[1] * dx + a[2] * (1 - dx) < b[1] * dx + b[2] * (1 - dx) end)
        for _, t in ipairs(row) do line[#line + 1] = t end
        for _, t in ipairs(hi) do line[#line + 1] = t end
        for _, t in ipairs(line) do
          if gk[key(t)] then seen_gate = true elseif seen_gate then after = after + 1 else before = before + 1 end
        end
        T.eq(before, after)
        local covers = false
        for _, t in ipairs(d.tiles) do if gk[key(t)] then covers = true end end
        if not covers then off = off + 1 end
      end
    end
  end
  T.eq(off, 0) -- the gates always cover the corridor
end)

T.it("features are deterministic", function()
  local l = layout(5, 8, "crashed_hulk")
  local m = A.assign(l, p(l, 9, { force = { treasure = "wreck_vault" } }), rcfg)
  for _, room in ipairs(l.rooms) do
    local a = A.features(l, room, m[room.id], p(l, 9), rcfg)
    T.deep(a, A.features(l, room, m[room.id], p(l, 9), rcfg))
  end
end)

T.it("the key room of a locked layout holds a puzzle (lock chamber or power gate), nowhere else", function()
  local kinds = {}
  for seed = 1, 120 do
    local l = layout(seed, 1 + seed % 10)
    local m = A.assign(l, p(l, seed), rcfg)
    for _, room in ipairs(l.rooms) do
      local def = rcfg.archetypes[m[room.id]]
      if room.role == "key" and l.lock then
        T.truthy(def.key_only, "key room: " .. m[room.id])
        kinds[m[room.id]] = true
      else
        T.truthy(not def.key_only, m[room.id] .. " outside the key room")
      end
    end
  end
  T.truthy(kinds.lock_chamber and kinds.power_gate)
end)
