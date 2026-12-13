-- Death penalty on the satchel (pure). The character's own inventory is never penalised.
local Death = {}

local MODES = {
  echo_cache = function(count) return count end,
  lose_half = function(count) return count - math.floor(count / 2) end,
  hardcore_reset = function() return 0 end,
}

--- stacks = { {name, count, ...} }. Returns kept, lost (same shape, empty entries dropped, order kept).
function Death.penalty(mode, stacks)
  local keep = MODES[mode]
  if not keep then error("[brood-delve] death penalty: unknown mode '" .. tostring(mode) .. "'", 2) end
  local kept, lost = {}, {}
  for _, s in ipairs(stacks) do
    local k = keep(s.count)
    if k > 0 then local c = {} for f, v in pairs(s) do c[f] = v end c.count = k kept[#kept + 1] = c end
    if s.count - k > 0 then local c = {} for f, v in pairs(s) do c[f] = v end c.count = s.count - k lost[#lost + 1] = c end
  end
  return kept, lost
end

return Death
