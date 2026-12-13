-- Versioned persistent state. Functions take the table to operate on (Factorio's `storage`
-- in game, a plain table in tests). Never call from on_load.
local DEFAULT_MIGRATIONS = require("scripts.core.migrations")

local Storage = {}

local function validate(migrations)
  local n = 0
  for k in pairs(migrations) do
    if type(k) ~= "number" then error("[brood-delve] storage: migration keys must be integers", 3) end
    if k > n then n = k end
  end
  for i = 1, n do
    if type(migrations[i]) ~= "function" then
      error("[brood-delve] storage: migrations must be contiguous from 1 (missing " .. i .. ")", 3)
    end
  end
  return n
end

function Storage.current_version(migrations)
  return validate(migrations or DEFAULT_MIGRATIONS)
end

--- Brings `st` to the latest schema version. Returns the number of migrations applied.
function Storage.migrate(st, migrations)
  migrations = migrations or DEFAULT_MIGRATIONS
  local target = validate(migrations)
  local from = st.version or 0
  if from > target then
    error("[brood-delve] storage: save is from a newer mod version (" .. from .. " > " .. target
      .. "), downgrade is not supported", 2)
  end
  for v = from + 1, target do
    migrations[v](st)
    st.version = v
  end
  return target - from
end

--- Fresh game: full current schema.
function Storage.init(st, migrations)
  return Storage.migrate(st, migrations)
end

return Storage
