-- Skin layers (1.1.0): graphics/entity/skins/<name>/<family>-<anim>-skin, one more layer after the mask layers of
-- the run, attack and dying animations, with the frame layout of the vanilla mask it covers (same slice,
-- frame_count, directions; scale and shift multiplier read from that mask). Masks are known by the "mask" flag or
-- by "-mask" in the file name (the vanilla biter attack masks have no flag).
local Skins = {}

local ART = "__brood-delve__/graphics/entity/skins/"
local LAYOUT = { "slice", "frame_count", "direction_count", "frame_sequence", "run_mode", "animation_speed" }

local function skin_layer(anim, file, what)
  local layers = anim and anim.layers
  if not layers then error("[brood-delve] skins: no layered animation for " .. what) end
  local last
  for i, l in ipairs(layers) do
    local f = l.filename or (l.filenames and l.filenames[1]) or ""
    if (l.flags and l.flags[1] == "mask") or f:find("-mask", 1, true) then last = i end
  end
  if not last then error("[brood-delve] skins: no mask layer for " .. what) end
  local mask, s = layers[last], (layers[last].scale or 0.5) * 2
  local opts = { scale = s * 0.5, multiply_shift = s, allow_forced_downscale = true }
  for _, k in ipairs(LAYOUT) do opts[k] = mask[k] end
  table.insert(layers, last + 1, util.sprite_load(file, opts))
end

--- Adds the skin { name, family } to the unit prototype `p` (a copy, before any rescale): run and attack layers,
--- and a corpse of its own "<p.name>-corpse" with the dying layer. Returns that corpse (to rescale and extend).
function Skins.apply(p, skin)
  local base = ART .. skin.name .. "/" .. skin.family
  skin_layer(p.run_animation, base .. "-run-skin", p.name .. " run")
  skin_layer(p.attack_parameters and p.attack_parameters.animation, base .. "-attack-skin", p.name .. " attack")
  local corpse = table.deepcopy(data.raw.corpse[p.corpse])
  if not corpse then error("[brood-delve] skins: no corpse " .. tostring(p.corpse) .. " for " .. p.name) end
  corpse.name = p.name .. "-corpse"
  corpse.hidden = true
  skin_layer(corpse.animation, base .. "-die-skin", p.name .. " die")
  p.corpse = corpse.name
  return corpse
end

--- Family of a vanilla unit name ("biter" / "spitter"), nil for anything else.
function Skins.family(unit_name)
  return (unit_name:find("biter", 1, true) and "biter") or (unit_name:find("spitter", 1, true) and "spitter") or nil
end

return Skins
