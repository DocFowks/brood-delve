-- Prefixed logging to factorio-current.log (falls back to print outside the game).
local Log = {}

local function emit(level, msg)
  local line = "[brood-delve] " .. level .. " " .. tostring(msg)
  if log then log(line) else print(line) end
end

local function debug_enabled()
  if not settings or not settings.global then return false end
  local s = settings.global["bd-debug-logging"]
  return s ~= nil and s.value == true
end

function Log.info(msg) emit("INFO", msg) end
function Log.warn(msg) emit("WARN", msg) end
function Log.error(msg) emit("ERROR", msg) end
function Log.debug(msg) if debug_enabled() then emit("DEBUG", msg) end end

return Log
