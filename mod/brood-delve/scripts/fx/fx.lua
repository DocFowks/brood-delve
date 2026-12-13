-- Runtime pixelfx effects: loops attached to an entity, one-shots at a position.
local cfg = require("prototypes.config.fx")
local index = cfg.enabled and require(cfg.index_module) or {}

local Fx = {}

local function ok(name, kind)
  return cfg.enabled and cfg[kind] and index[name] ~= nil and helpers.is_valid_animation_path(cfg.prefix .. name)
end

--- Loop following an entity (destroyed with it or with its surface). Returns the render object or nil.
function Fx.attach(name, entity, kind)
  if not (entity and entity.valid and ok(name, kind or "portal")) then return nil end
  local e = index[name]
  return rendering.draw_animation({ animation = cfg.prefix .. name, target = entity, surface = entity.surface,
    animation_speed = e.frames / e.ticks, render_layer = "object" })
end

--- Tick (from the effect's start) at which its own actor appears, or nil when the effect is off.
function Fx.swap_ticks(name)
  return ok(name, "events") and index[name].swap or nil
end

--- One-shot played once from its first frame, at a position or following an entity (its ground
--- point on the entity's position). Returns the render object or nil.
function Fx.play(name, surface, position)
  if not (surface and surface.valid and ok(name, "events")) then return nil end
  local e = index[name]
  return rendering.draw_animation({ animation = cfg.prefix .. name, target = position, surface = surface,
    animation_speed = e.frames / e.ticks, animation_frame = 0, time_to_live = e.ticks,
    render_layer = "higher-object-above" })
end

return Fx
