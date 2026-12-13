-- One AnimationPrototype per pixelfx effect (draw with rendering.draw_animation), plus the layers
-- helper the entity prototypes use to blend an effect into their own animation.
local cfg = require("prototypes.config.fx")

local Fx = {}

local DIR = "__brood-delve__/graphics/fx/"

--- Effects present in graphics/fx/index.lua (empty when fx are off).
function Fx.index()
  if not cfg.enabled then return {} end
  return require(cfg.index_module)
end

-- util.sprite_load only takes size, shift and line_length from a sidecar: the rest is copied here.
local function load(path, extra)
  local side = require(path)
  local t = table.deepcopy(extra or {})
  t.frame_count, t.animation_speed, t.scale = side.frame_count, side.animation_speed, side.scale
  return util.sprite_load(path, t)
end

--- Layers of an effect: color (normal blend) then light (glow, additive). `extra` is merged into each.
function Fx.layers(name, extra)
  local e = Fx.index()[name]
  if not e then return {} end
  local layers = {}
  if e.color then layers[#layers + 1] = load(DIR .. name, extra) end
  local glow = table.deepcopy(extra or {})
  glow.draw_as_glow, glow.blend_mode = true, "additive"
  layers[#layers + 1] = load(DIR .. name .. "-glow", glow)
  return layers
end

--- Data stage only: declares the animation prototypes.
function Fx.declare()
  local protos = {}
  for name in pairs(Fx.index()) do
    protos[#protos + 1] = { type = "animation", name = cfg.prefix .. name, layers = Fx.layers(name) }
  end
  if #protos > 0 then data:extend(protos) end
end

return Fx
