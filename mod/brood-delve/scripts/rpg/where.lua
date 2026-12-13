-- Dungeon lookup without requiring the dungeon modules (keeps the rpg modules free of require cycles).
local Where = {}

function Where.dungeon(surface_index)
  for _, inst in pairs(storage.instances) do
    if inst.surface_index == surface_index and inst.state ~= "deleting" then return inst end
  end
end

--- Is `other` a foe of `force`? Not the same force, not a friend, not neutral. A cease-fire does not
--- count: is_enemy() is false under a cease-fire, but damage dealt on purpose still earns the bonus.
function Where.hostile(force, other)
  return force ~= other and other.name ~= "neutral" and not force.get_friend(other)
end

return Where
