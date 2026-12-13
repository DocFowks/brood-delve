-- Monster adornments (1.1.0): sprites drawn on dungeon creatures with rendering.draw_sprite, targeted on the
-- unit (they follow it and the engine removes them with it). Config: prototypes/config/adornments.lua.
-- Only the boss arena sigil is updated afterwards (slow turn): inst.boss.sigil, see Adorn.tick_bosses.
local cfg = require("prototypes.config.adornments")
local pcfg = require("prototypes.config.population")

local Adorn = {}

local function sprite(file) return cfg.prefix .. file end

--- Selection box of the entity: width and top (tiles, relative to its position).
local function box(entity)
  local b = entity.prototype.selection_box
  return b.right_bottom.x - b.left_top.x, b.left_top.y
end

local function draw(entity, file, scale, offset, layer, tint)
  return rendering.draw_sprite({
    sprite = sprite(file), surface = entity.surface, target = { entity = entity, offset = offset },
    x_scale = scale, y_scale = scale, render_layer = layer, tint = tint,
  })
end

local function with_alpha(c, a) return { r = (c.r or c[1]) * a, g = (c.g or c[2]) * a, b = (c.b or c[3]) * a, a = a } end

--- Elite: ring under the feet in the affix color, the affix crest above the head.
function Adorn.elite(entity, affix)
  local e, a = cfg.elite, pcfg.elite.affixes[affix]
  if not (entity.valid and a) then return end
  local w, top = box(entity)
  draw(entity, e.ring.file, w * e.ring.size / cfg.sprite_tiles, { 0, 0 }, e.ring.layer, with_alpha(a.color, e.ring.alpha))
  local crest = e.crests[affix]
  if crest then
    draw(entity, crest, e.crest.size / cfg.sprite_tiles, { 0, top - e.crest.above - e.crest.size / 2 }, e.crest.layer,
      e.tinted[affix] and a.color or nil)
  end
end

--- Hive-adapted unit: the sigil of the damage type it resists.
function Adorn.adapted(entity, dtype)
  local c = cfg.adapted
  if not entity.valid then return end
  local _, top = box(entity)
  draw(entity, c.prefix .. dtype, c.size / cfg.sprite_tiles, { 0, top - c.above - c.size / 2 }, c.layer)
end

--- Boss: arena sigil under it (returned, turned by tick_bosses) and its crown.
function Adorn.boss(id, entity)
  local c = cfg.boss
  if not entity.valid then return end
  local w, top = box(entity)
  local sigil
  if c.sigil_for[id] then
    sigil = draw(entity, c.sigil.file, w * c.sigil.size / cfg.sprite_tiles, { 0, 0 }, c.sigil.layer,
      with_alpha({ 1, 1, 1 }, c.sigil.alpha))
  end
  local crown = c.crowns[id]
  if crown then draw(entity, crown, c.crown.size / cfg.sprite_tiles, { 0, top - c.crown.above - c.crown.size / 2 }, c.crown.layer) end
  return sigil
end

Adorn.turn_period = cfg.boss.sigil.turn_period

--- Turns the arena sigils of the living bosses (on_nth_tick turn_period).
function Adorn.tick_bosses()
  for _, inst in pairs(storage.instances) do
    local s = inst.boss and inst.boss.sigil
    if s then
      if s.valid then s.orientation = (s.orientation + cfg.boss.sigil.turn_step) % 1 else inst.boss.sigil = nil end
    end
  end
end

return Adorn
