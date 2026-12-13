-- Minimal test harness (Lua 5.2, no external deps).
local T = { passed = 0, failed = 0, failures = {}, current = "?" }

local function fmt(v)
  if type(v) == "table" then
    local parts = {}
    for i, x in ipairs(v) do parts[i] = tostring(x) end
    return "{" .. table.concat(parts, ", ") .. "}"
  end
  return tostring(v)
end

function T.suite(name) T.current = name end

function T.it(name, fn)
  local ok, err = pcall(fn)
  if ok then
    T.passed = T.passed + 1
  else
    T.failed = T.failed + 1
    T.failures[#T.failures + 1] = T.current .. " > " .. name .. ": " .. tostring(err)
  end
end

function T.eq(actual, expected, msg)
  if actual ~= expected then
    error((msg or "eq") .. ": expected " .. fmt(expected) .. ", got " .. fmt(actual), 2)
  end
end

function T.same(actual, expected, msg)
  if #actual ~= #expected then
    error((msg or "same") .. ": length " .. #actual .. " ~= " .. #expected .. " " .. fmt(actual), 2)
  end
  for i = 1, #expected do
    if actual[i] ~= expected[i] then
      error((msg or "same") .. ": [" .. i .. "] expected " .. fmt(expected) .. ", got " .. fmt(actual), 2)
    end
  end
end

--- Deep structural equality (tables compared key by key, recursively).
local function deep_eq(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not deep_eq(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
T.deep_eq = deep_eq

function T.deep(actual, expected, msg)
  if not deep_eq(actual, expected) then error((msg or "deep") .. ": tables differ", 2) end
end

function T.truthy(v, msg) if not v then error(msg or "expected truthy", 2) end end

function T.raises(fn, pattern)
  local ok, err = pcall(fn)
  if ok then error("expected an error", 2) end
  if pattern and not tostring(err):find(pattern) then
    error("error '" .. tostring(err) .. "' does not match '" .. pattern .. "'", 2)
  end
end

return T
