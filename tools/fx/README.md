# pixelfx → Factorio

Exports [pixelfx](https://github.com/patch-gg/pixelfx) effects (MIT) as Factorio animations.

```
node tools/fx/dump_frames.mjs tools/fx/fx_spec.json .dev/fx-dump [name ...]   # pixelfx checkout: $PIXELFX_DIR, else ~/tools/pixelfx
python -I tools/fx/build_fx.py                                               # all effects (rewrites graphics/fx/index.lua)
```

- `fx_spec.json`: one entry per effect (keys described in its `_doc`).
- Output: `mod/brood-delve/graphics/fx/<name>-glow.png` (light buffer: `draw_as_glow`, additive) and
  `<name>.png` (color buffer + "day" copy of the light, normal blend), each with a `util.sprite_load` sidecar
  (frame_count, animation_speed, scale read by `prototypes/fx.lua`), sheets split over several files past 4096 px.
- 30 fps (one frame every 2 ticks). Loops longer than 3 s are cut and cross-faded over 0.5 s.
- Stored at 0.375 × HR, drawn at scale 1.333: the frames are blurred, so the lower resolution does not show
  (total ≈ 150 MB of VRAM).
- Previews (a few frames over a dark ground): `.dev/fx-preview/<name>.png`.
- In game: `prototypes/config/fx.lua` (switches), entrance loops are layers of the entrance animation,
  `scripts/fx/fx.lua` (`Fx.attach` loop on an entity, `Fx.play` one-shot).
