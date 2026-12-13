#!/usr/bin/env node
// Dump the color and light buffers of pixelfx effects as separate RGBA frame strips (native resolution).
//
//   node tools/fx/dump_frames.mjs <spec.json> <out_dir> [name...]
//
// pixelfx checkout: $PIXELFX_DIR, else ~/tools/pixelfx. For each spec entry, writes
// <out_dir>/<name>/{color,light}.png (frames side by side) and meta.json (w, h, n, fps, loop).
import { readFileSync, mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { homedir } from "node:os";
import { pathToFileURL } from "node:url";

const [specFile, outDir, ...only] = process.argv.slice(2);
if (!specFile || !outDir) {
  console.error("usage: node tools/fx/dump_frames.mjs <spec.json> <out_dir> [name...]");
  process.exit(2);
}
const PIXELFX = process.env.PIXELFX_DIR ?? join(homedir(), "tools", "pixelfx");
const lib = await import(pathToFileURL(join(PIXELFX, "tools", "lib", "fxlib.mjs")).href);
const { encodePNG } = await import(pathToFileURL(join(PIXELFX, "tools", "lib", "png.mjs")).href);

const spec = JSON.parse(readFileSync(specFile, "utf8"));
let failed = 0;
for (const fx of spec.effects) {
  if (only.length && !only.includes(fx.name)) continue;
  try {
    const eff = await lib.loadEffect(fx.effect);
    const r = lib.renderFrames(eff, { actor: false, bg: "none", seed: fx.seed, options: fx.options ?? {} });
    const { w, h, n } = r;
    const color = new Uint8Array(w * n * h * 4), light = new Uint8Array(w * n * h * 4);
    r.frames.forEach((f, i) => {
      for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
        const s = y * w + x, d = (y * w * n + i * w + x) * 4;
        const c = f.raw[s], l = f.light[s];
        // packed as 0xAABBGGRR (little-endian RGBA)
        color[d] = c & 255; color[d + 1] = (c >>> 8) & 255; color[d + 2] = (c >>> 16) & 255; color[d + 3] = c >>> 24;
        const lr = l & 255, lg = (l >>> 8) & 255, lb = (l >>> 16) & 255;
        light[d] = lr; light[d + 1] = lg; light[d + 2] = lb; light[d + 3] = Math.max(lr, lg, lb);
      }
    });
    const dir = join(outDir, fx.name);
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, "color.png"), encodePNG(w * n, h, color));
    writeFileSync(join(dir, "light.png"), encodePNG(w * n, h, light));
    writeFileSync(join(dir, "meta.json"), JSON.stringify({ w, h, n, fps: r.fps, loop: !!eff.meta.loop,
      origin: eff.meta.origin, effect: fx.effect }));
    console.log(`${fx.name}  ${fx.effect}  ${n} frames ${w}x${h}`);
  } catch (e) {
    failed++;
    console.error(`${fx.name}  FAILED: ${e.stack ?? e}`);
  }
}
process.exit(failed ? 1 : 0);
