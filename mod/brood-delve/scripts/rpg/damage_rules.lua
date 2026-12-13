-- Scripted damage bonus rules (pure).
local D = {}

--- dmg = Stats.total(...).dmg; ctx = { source = character|turret|companion, elite, explosion, in_dungeon }.
function D.bonus(dmg, ctx)
  local b = 0
  if ctx.source == "character" then
    b = b + (dmg.all or 0)
    if ctx.explosion then b = b + (dmg.explosion or 0) end
  elseif ctx.source == "turret" then
    if ctx.in_dungeon then b = b + (dmg.turret or 0) end
  elseif ctx.source == "companion" then
    b = b + (dmg.companion or 0)
  end
  if ctx.elite and (ctx.source == "character" or ctx.source == "companion") then b = b + (dmg.elite or 0) end
  return b
end

--- Wraps a handler so that calls made while it runs (the event fired again by the extra damage it
--- deals) are ignored: no recursion, no bonus on the bonus.
function D.guarded(fn)
  local busy = false
  return function(...)
    if busy then return end
    busy = true
    local ok, err = pcall(fn, ...)
    busy = false
    if not ok then error(err, 0) end
  end
end

return D
