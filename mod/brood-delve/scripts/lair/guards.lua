-- Vanilla enemy guards around a lair entrance.
local cfg = require("prototypes.config.lairs")
local hash = require("scripts.core.hash")
local Rng = require("scripts.core.rng")

local Guards = {}

function Guards.budget(tier)
  return cfg.guards.budget_base + cfg.guards.budget_per_tier * tier
end

local function alive_count(lair)
  local n = 0
  for i = #lair.guards, 1, -1 do
    if lair.guards[i].valid then n = n + 1 else table.remove(lair.guards, i) end
  end
  return n
end

--- Spends `budget` on guards from the tier roster, capped by max_count. Returns guards created.
function Guards.spawn(lair, budget)
  local entity = lair.entity
  if not (entity and entity.valid) then return 0 end
  local surface = entity.surface
  local roster = {}
  for _, r in ipairs(cfg.guards.roster) do
    if lair.tier >= r.min_tier and lair.tier <= r.max_tier then roster[#roster + 1] = r end
  end
  if #roster == 0 then return 0 end
  local rng = Rng.new(hash.combine(lair.seed, "guards", lair.tier, #lair.guards))
  local created, attempts = 0, 0
  while budget > 0 and alive_count(lair) < cfg.guards.max_count and attempts < 3 * cfg.guards.max_count do
    attempts = attempts + 1
    local affordable = {}
    for _, r in ipairs(roster) do if r.cost <= budget then affordable[#affordable + 1] = r end end
    if #affordable == 0 then break end
    local pick = rng:pick(affordable)
    local angle = rng:float() * 2 * math.pi
    local radius = cfg.guards.ring_min + rng:float() * (cfg.guards.ring_max - cfg.guards.ring_min)
    local want = { x = lair.position.x + math.cos(angle) * radius, y = lair.position.y + math.sin(angle) * radius }
    if surface.is_chunk_generated({ math.floor(want.x / 32), math.floor(want.y / 32) }) then
      local pos = surface.find_non_colliding_position(pick.name, want, 4, 1)
      if pos then
        local guard = surface.create_entity({ name = pick.name, position = pos, force = "enemy" })
        if guard then
          lair.guards[#lair.guards + 1] = guard
          created = created + 1
          budget = budget - pick.cost
        end
      end
    end
  end
  return created
end

function Guards.clear(lair)
  for _, guard in ipairs(lair.guards) do
    if guard.valid then guard.destroy() end
  end
  lair.guards = {}
end

return Guards
