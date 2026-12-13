-- pixelfx effect layers (graphics/fx, built by tools/fx/build_fx.py). Pure data, data and control stage.
return {
  enabled = true,          -- master switch: off = no fx prototypes, entities keep their plain sprites
  entrance = true,         -- ambient loop on custom lair entrance sprites (needs lairs entrance.custom_sprite)
  portal = true,           -- loop on the dungeon exit portal
  caches = true,           -- glow loops on Brood Caches and Echo Caches
  events = true,           -- one-shot effects (dungeon arrival, lock / cache opening)
  prefix = "bd-fx-",       -- animation prototype name = prefix .. effect name
  index_module = "graphics.fx.index",
}
