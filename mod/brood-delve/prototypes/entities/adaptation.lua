-- Hive adaptation variants (M8) "bd-<unit>-adapt-<type>": deep copies of the vanilla biters and spitters with
-- +resist % against one damage type and that type's tint on the mask layers. Skipped when the startup
-- setting bd-enable-adaptation is off (the runtime then never asks for them).
local cfg = require("prototypes.config.adaptation")

if not settings.startup["bd-enable-adaptation"].value then return end

local SKIP = { icon = true, icons = true }

local function tint(t, color)
  if type(t) ~= "table" then return end
  if (t.filename or t.filenames or t.stripes) and t.tint and not t.draw_as_shadow then t.tint = color end
  for key, v in pairs(t) do
    if not SKIP[key] and type(v) == "table" then tint(v, color) end
  end
end

local out = {}
for _, unit in ipairs(cfg.units) do
  local proto = data.raw.unit[unit]
  if not proto then error("[brood-delve] adaptation: no unit prototype '" .. unit .. "'") end
  for _, dtype in ipairs(cfg.types) do
    local p = table.deepcopy(proto)
    p.name = "bd-" .. unit .. "-adapt-" .. dtype
    p.localised_name = { "bd-meta.adapted-name", { "entity-name." .. unit }, { "damage-type-name." .. dtype } }
    p.autoplace = nil
    p.hidden = true
    p.factoriopedia_simulation = nil
    local res, found = p.resistances or {}, false
    for _, r in ipairs(res) do
      if r.type == dtype then r.percent = math.min(95, (r.percent or 0) + cfg.resist); found = true end
    end
    if not found then res[#res + 1] = { type = dtype, percent = cfg.resist } end
    p.resistances = res
    for key, v in pairs(p) do
      if not SKIP[key] and type(v) == "table" then tint(v, cfg.tints[dtype]) end
    end
    out[#out + 1] = p
  end
end
data:extend(out)
