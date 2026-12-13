-- Lock & key on the room graph (pure). The lock is a critical-path edge that is a bridge to the boss;
-- the key lies on the start side. Loops are later added on one side only, so the lock stays a bridge.
local LockKey = {}

local function reach(g, skip_edge)
  local adj = {}
  for i = 1, #g.rooms do adj[i] = {} end
  for i, e in ipairs(g.edges) do
    if i ~= skip_edge then
      adj[e.a][#adj[e.a] + 1] = e.b
      adj[e.b][#adj[e.b] + 1] = e.a
    end
  end
  local seen, q, i = { [g.start] = true }, { g.start }, 1
  while q[i] do
    for _, n in ipairs(adj[q[i]]) do
      if not seen[n] then seen[n] = true; q[#q + 1] = n end
    end
    i = i + 1
  end
  return seen, adj
end
LockKey.reach = reach

local function edge_index(g, a, b)
  for i, e in ipairs(g.edges) do
    if (e.a == a and e.b == b) or (e.a == b and e.b == a) then return i end
  end
end

--- Returns lock_edge_index, key_room_id, side (side[room] = true on the start side), or nil when the
--- critical path is too short (fewer than 3 edges).
function LockKey.choose(g, rng)
  local p = g.path
  local cands = {}
  for i = 2, #p - 2 do cands[#cands + 1] = edge_index(g, p[i], p[i + 1]) end
  if #cands == 0 then return nil end
  local lock = rng:pick(cands)
  local side, adj = reach(g, lock)
  local leaves, others, critical = {}, {}, {}
  for id in pairs(side) do
    if id ~= g.start then
      local r = g.rooms[id]
      if not r.critical and #adj[id] == 1 then leaves[#leaves + 1] = id
      elseif not r.critical then others[#others + 1] = id
      else critical[#critical + 1] = id end
    end
  end
  table.sort(leaves); table.sort(others); table.sort(critical)
  local pool = #leaves > 0 and leaves or (#others > 0 and others or critical)
  return lock, rng:pick(pool), side
end

--- Checks the lock & key invariants. Returns true or false, reason.
function LockKey.check(g)
  if not g.lock then return false, "no lock" end
  local e = g.edges[g.lock]
  if not (e and e.lock) then return false, "lock edge not flagged" end
  if not g.key or g.key == g.start then return false, "key missing or in the antechamber" end
  local seen = reach(g, g.lock)
  if seen[g.boss] then return false, "boss reachable around the lock" end
  if not seen[g.key] then return false, "key behind the lock" end
  return true
end

return LockKey
