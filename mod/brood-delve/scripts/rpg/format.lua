-- Display of effect values (pure): percent, seconds or plain numbers, one decimal at most.
local Format = {}

local PERCENT_VAL = { kill_heal = true, loot_mult = true, mask_mult = true, damage_taken = true,
                      damage_reduction = true, xp_mult = true }
local TICKS_VAL = { mask_ticks = true, mask_cooldown = true }

function Format.number(n)
  n = math.floor(n * 10 + 0.5) / 10
  if n == math.floor(n) then return string.format("%d", n) end
  return string.format("%.1f", n)
end

function Format.signed(n) return (n >= 0 and "+" or "") .. Format.number(n) end

--- Value of effect `e` as shown to the player (percent points, seconds, or as is).
function Format.effect(e, v)
  if e.type == "dmg" or (e.type == "mod" and e.mod:find("_modifier$")) or (e.type == "val" and PERCENT_VAL[e.key]) then
    return Format.number(v * 100)
  elseif e.type == "val" and TICKS_VAL[e.key] then
    return Format.number(v / 60)
  end
  return Format.number(v)
end

return Format
