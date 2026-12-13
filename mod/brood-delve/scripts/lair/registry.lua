-- Lair records in storage and their indexes.
local Registry = {}

local CHUNK = 32

function Registry.region_key(surface_index, rx, ry) return surface_index .. ":" .. rx .. ":" .. ry end

function Registry.chunk_key_at(surface_index, position)
  return surface_index .. ":" .. math.floor(position.x / CHUNK) .. ":" .. math.floor(position.y / CHUNK)
end

function Registry.get(id) return storage.lairs[id] end

--- Lair whose entrance lies in the given chunk, or nil.
function Registry.at_chunk(surface_index, cx, cy)
  local id = storage.lair_chunk_index[surface_index .. ":" .. cx .. ":" .. cy]
  return id and storage.lairs[id] or nil
end

function Registry.at_position(surface_index, position)
  local id = storage.lair_chunk_index[Registry.chunk_key_at(surface_index, position)]
  return id and storage.lairs[id] or nil
end

function Registry.region_done(surface_index, rx, ry)
  return storage.lair_by_region[Registry.region_key(surface_index, rx, ry)] ~= nil
end

--- Records the evaluation of a region: a lair id, false (no lair drawn) or "rejected:<reason>".
function Registry.mark_region(surface_index, rx, ry, value)
  storage.lair_by_region[Registry.region_key(surface_index, rx, ry)] = value
end

function Registry.reject(reason)
  storage.lair_rejections[reason] = (storage.lair_rejections[reason] or 0) + 1
end

function Registry.add(lair)
  local id = storage.next_id.lair
  storage.next_id.lair = id + 1
  lair.id = id
  storage.lairs[id] = lair
  storage.lair_chunk_index[Registry.chunk_key_at(lair.surface_index, lair.position)] = id
  return lair
end

return Registry
