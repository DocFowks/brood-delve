-- Player RPG profile, stored in storage.players[index] next to the dungeon fields (return_point,
-- satchel...). stats = cached Stats.total (no condition), applied = { unit, mods, low } (modifiers
-- this mod set on that character).
local Profile = {}

function Profile.get(index)
  local p = storage.players[index]
  if not p then p = {}; storage.players[index] = p end
  p.level = p.level or 1
  p.xp = p.xp or 0
  p.talents = p.talents or {}
  p.abilities = p.abilities or {}
  p.companions = p.companions or {}
  p.boons = p.boons or {}
  return p
end

--- The profile when it exists (no creation).
function Profile.peek(index)
  local p = storage.players[index]
  return p and p.level and p or nil
end

return Profile
