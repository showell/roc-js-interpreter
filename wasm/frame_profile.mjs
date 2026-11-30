// The corner kick's frame timed under node, the page module's `draw` beside
// corner.js + raster.js, as canvas/corner/kava_page_check.mjs times it, with
// the module's own call (`exports.draw`) and the blit into the page's bytes
// apart. frame_profile.shale runs it:
//
//   node wasm/frame_profile.mjs MODULE.wasm
//
// Each time is the median of 9 runs after 3 warm-ups, at 960 by 540, t=7.1.

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const [module_path] = process.argv.slice(2);
const bytes = readFileSync(module_path);
const read = (name) => readFileSync(join(here, "..", name), "utf8");
const { frame, raster, raster_black, wasm_module } = new Function(
	read("canvas/campfire/math.js") + "\n" + read("canvas/font/font.js") + "\n" + read("canvas/corner/corner.js") + "\n" + read("canvas/campfire/raster.js") + "\n" + read("canvas/campfire/wasm_convention.js") + "\nreturn { frame, raster, raster_black, wasm_module };",
)();

function fnv1a(pixels) {
	let h = 2166136261;
	for (let i = 0; i < pixels.length; i++) h = Math.imul(h ^ pixels[i], 16777619) >>> 0;
	return h >>> 0;
}
function median_ms(work) {
	for (let i = 0; i < 3; i++) work();
	const times = [];
	for (let i = 0; i < 9; i++) {
		const started = performance.now();
		work();
		times.push(performance.now() - started);
	}
	times.sort((a, b) => a - b);
	return times[4];
}

const W = 960;
const H = 540;
const T = 7.1;
let said = "";
const scene = await wasm_module(bytes, (text) => { said += text; });
const out = new Uint8ClampedArray(W * H * 4);
if (!scene.draw(T, W, H, out)) throw new Error("the module trapped: " + said);
const same = fnv1a(out) === fnv1a(raster(frame(T), W, H, raster_black(W, H)));

const js_ms = median_ms(() => raster(frame(T), W, H, raster_black(W, H)));
const js_frame_ms = median_ms(() => frame(T));
const wasm_ms = median_ms(() => { if (!scene.draw(T, W, H, out)) throw new Error("trapped: " + said); });
console.log("frame at " + W + "x" + H + " t=" + T + ", median of 9: corner.js + raster.js " + js_ms.toFixed(1) + " ms (frame alone " + js_frame_ms.toFixed(1) + " ms); wasm draw + blit " + wasm_ms.toFixed(1) + " ms; pixels " + (same ? "the same" : "DIFFER"));
if (!same) process.exit(1);
