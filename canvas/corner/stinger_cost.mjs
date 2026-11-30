// The cost of the stinger's frames on the all-KavaScript page, in node:
// kava's strip of the page's whole module (math.kava, font.kava, scene.kava, corner.kava,
// raster.kava and kava_scene.kava, as kava_page_check.shale joins them), its
// `draw(t, px, w, h)` timed at 960 by 540. The strip is the module's own
// program in JavaScript, so its held pictures work as the wasm's do.
//
//   node canvas/corner/stinger_cost.mjs STRIP.js [PAGE_MS]
//
// It prints two things:
// - each frame's draw across the first stinger (30.70 to 31.80), stepped
//   at 1/60 s in order, as a 60 fps driver would call it, and a frame of
//   the live play (t 26) for scale;
// - the frames a slow driver shows across 30.0 to 32.5: each frame's
//   interval is its draw's cost, scaled so the live frame costs PAGE_MS
//   (140 unset, the page's average on a watcher's screen), rounded up to
//   the next 1/60 s vsync, and the clock steps by it, as kava_driver.js's.
//
// Each draw runs once, in order (a held picture is only reused by the
// frame after the one that made it), after a warm-up of 20 live frames.

import { readFileSync } from "node:fs";

const [strip_path, page_text] = process.argv.slice(2);
const page_ms = page_text === undefined ? 140 : Number(page_text);
const { buffer, draw, stinger_at, timeline, THE_PLAY } = new Function(
	readFileSync(strip_path, "utf8") + "\nreturn { buffer, draw, stinger_at, timeline, THE_PLAY };",
)();
const W = 960;
const H = 540;
const px = buffer(W, H);
const S = THE_PLAY;
const sting = (t) => stinger_at(S, timeline(S, t).wall);

function timed(t) {
	const started = performance.now();
	draw(t, px, W, H);
	return performance.now() - started;
}

for (let i = 0; i < 20; i++) timed(20 + 0.1 * i);
let live = Infinity;
for (let i = 0; i < 5; i++) live = Math.min(live, timed(26 + 0.001 * i));
console.log("live frame (t 26, least of 5): " + live.toFixed(1) + " ms");

const costs = [];
for (let t = 30.7; t <= 31.8; t += 1 / 60) {
	const u = sting(t);
	costs.push({ t, u, ms: timed(t) });
}
const in_sting = costs.filter((c) => c.u >= 0);
const sum = in_sting.reduce((a, c) => a + c.ms, 0);
console.log("first stinger at 60 fps: " + in_sting.length + " frames, " + (sum / in_sting.length).toFixed(1) + " ms a frame on average, " +
	Math.max(...in_sting.map((c) => c.ms)).toFixed(1) + " the most, " + (sum / in_sting.length / live).toFixed(2) + "x the live frame");
let line = "  by u:";
for (let k = 0; k < in_sting.length; k += 6) line += " " + in_sting[k].u.toFixed(2) + ":" + in_sting[k].ms.toFixed(0);
console.log(line);

const scale = page_ms / live;
const vsync = 1000 / 60;
let clock = 30;
const shown = [];
for (let i = 0; i < 20; i++) timed(29 + 0.05 * i);
while (clock < 32.5) {
	const ms = timed(clock) * scale;
	const interval = Math.ceil(ms / vsync - 1e-9) * vsync;
	shown.push({ clock, u: sting(clock), interval });
	clock += Math.min(1, interval / 1000);
}
console.log("a driver at " + page_ms + " ms a live frame, 30.0 to 32.5: " + shown.length + " frames");
for (const f of shown) console.log("  t " + f.clock.toFixed(3) + (f.u >= 0 ? "  stinger u=" + f.u.toFixed(2) : "") + "  next after " + f.interval.toFixed(0) + " ms");
const s = shown.filter((f) => f.u >= 0);
console.log("  stinger frames: " + s.length + ", intervals " + s.map((f) => f.interval.toFixed(0)).join(" "));
