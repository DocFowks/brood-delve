-- Elite variants "bd-<base>-elite" of every unit and worm in the population rosters: deep copies with
-- more health, a bigger sprite (every layer, shadows included) and the elite tint on the tinted mask layers.
local cfg = require("prototypes.config.population")
local Population = require("scripts.dungeon.gen.population")
local Skins = require("prototypes.skins")

local E = cfg.elite
local SKIP = { icon = true, icons = true }

-- Scales every sprite-like table (has filename / filenames / stripes) and tints its mask layers.
local function rework(t, k)
  if type(t) ~= "table" then return end
  if t.filename or t.filenames or t.stripes then
    t.scale = (t.scale or 1) * k
    if t.shift then t.shift = { (t.shift[1] or t.shift.x or 0) * k, (t.shift[2] or t.shift.y or 0) * k } end
    if t.tint and not t.draw_as_shadow then t.tint = E.tint end
  end
  for key, v in pairs(t) do
    if not SKIP[key] and key ~= "shift" and type(v) == "table" then rework(v, k) end
  end
end

local function elite(proto)
  local p = table.deepcopy(proto)
  p.name = Population.elite_name(proto.name)
  p.localised_name = { "bd.elite-name", { "entity-name." .. proto.name } }
  p.max_health = proto.max_health * E.hp_mult
  p.autoplace = nil
  p.hidden = true
  p.factoriopedia_simulation = nil
  local family = proto.type == "unit" and Skins.family(proto.name)
  local skin = family and E.skins[family]
  local corpse = skin and Skins.apply(p, skin)
  for key, v in pairs(p) do
    if not SKIP[key] and type(v) == "table" then rework(v, E.scale) end
  end
  if corpse then
    for key, v in pairs(corpse) do if not SKIP[key] and type(v) == "table" then rework(v, E.scale) end end
  end
  return p, corpse
end

local seen, out = {}, {}
for _, roster in pairs(cfg.rosters) do
  for _, e in ipairs(roster) do
    if (e.kind == "unit" or e.kind == "worm") and not seen[e.name] then
      seen[e.name] = true
      local proto = data.raw.unit[e.name] or data.raw.turret[e.name]
      if not proto then error("[brood-delve] elites: no unit or turret prototype '" .. e.name .. "'") end
      local p, corpse = elite(proto)
      out[#out + 1] = p
      if corpse then out[#out + 1] = corpse end
    end
  end
end
table.sort(out, function(a, b) return a.name < b.name end)
data:extend(out)

-- Commander aura: a speed sticker (vanilla stickers only slow down).
local cmd = E.affixes.commander
data:extend({
  {
    type = "sticker",
    name = cmd.sticker,
    hidden = true,
    flags = { "not-on-map" },
    duration_in_ticks = cmd.period + 30,
    target_movement_modifier = cmd.speed,
  },
})
