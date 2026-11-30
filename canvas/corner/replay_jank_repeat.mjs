// The frame cost at a few chosen times, each run REPS times in rounds (one
// of every time a round, so box noise lands on all of them alike), and the
// median and the least of each: the wasm module's draw, raster.js over
// corner.js's frame, corner.js's frame alone, and the heap one wasm frame
// takes (exports.heap past the frame's start).
//
//   node canvas/corner/replay_jank_repeat.mjs DIR REPS T1,T2,...

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const [dir, reps_text, times_text] = process.argv.slice(2);
const reps = Number(reps_text);
const times = times_text.split(",").map(Number);
const read = (p) => readFileSync(p, "utf8");
const { frame, raster, raster_black, wasm_module } = new Function(
	read(join(dir, "math.js")) + "\n" + read(join(dir, "corner.js")) + "\n" + read(join(here, "../campfire/raster.js")) + "\n" +
	read(join(dir, "wasm_convention.js")) + "\nreturn { frame, raster, raster_black, wasm_module };",
)();
const base64 = read(join(dir, "kava_module.js")).match(/"([A-Za-z0-9+/=]+)"/)[1];
const bytes = Buffer.from(base64, "base64");

// The heap's value after a draw, through the instance the convention makes:
// wrap WebAssembly.instantiate to keep the exports.
let exports = null;
const instantiate = WebAssembly.instantiate;
WebAssembly.instantiate = async (b, imports) => {
	const made = await instantiate(b, imports);
	exports = made.instance.exports;
	return made;
};
const scene = await wasm_module(bytes, (text) => { throw new Error(text); });
const W = 960;
const H = 540;
const out = new Uint8ClampedArray(W * H * 4);

const timed = (work) => { const s = performance.now(); work(); return performance.now() - s; };
const cols = { wasm: {}, js: {}, frame: {}, heap: {} };
for (const t of times) for (const c in cols) cols[c][t] = [];
for (const t of times) scene.draw(t, W, H, out);
for (let r = 0; r < reps; r++) {
	for (const t of times) {
		cols.wasm[t].push(timed(() => scene.draw(t, W, H, out)));
		cols.heap[t].push(exports.heap.value);
		const black = raster_black(W, H);
		cols.js[t].push(timed(() => raster(frame(t), W, H, black)));
		cols.frame[t].push(timed(() => frame(t)));
	}
}
const median = (l) => { const s = [...l].sort((a, b) => a - b); return s[s.length >> 1]; };
console.log("t\twasm_med\twasm_min\tjs_med\tjs_min\tframe_med\tframe_min\theap_end_bytes\tmemory_bytes");
for (const t of times) {
	console.log([t, median(cols.wasm[t]).toFixed(1), Math.min(...cols.wasm[t]).toFixed(1), median(cols.js[t]).toFixed(1), Math.min(...cols.js[t]).toFixed(1),
		median(cols.frame[t]).toFixed(1), Math.min(...cols.frame[t]).toFixed(1), Number(cols.heap[t][0]), exports.memory.buffer.byteLength].join("\t"));
}
