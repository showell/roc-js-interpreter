// Frame by frame across the broadcast's whole cycle, at 960 by 540: the
// wasm module's draw (the KavaScript page's), raster.js over corner.js's
// frame (the same picture in JavaScript), and corner.js's frame alone (the
// JS page's work before the browser's own canvas fills it). Each row also
// counts the polygons and the pixels the fill blends, and names the shot.
//
//   node canvas/corner/replay_jank_frames.mjs DIR STEP OUT.tsv [FROM TO]
//
// DIR holds the published page's files (corner.js, math.js,
// wasm_convention.js, kava_module.js); STEP is the story-clock step in
// seconds; FROM and TO (wall seconds) narrow it to a stretch. raster.js is this checkout's canvas/campfire/raster.js. Each
// side runs once a sample after a warm-up over the first ten samples, so a
// row is one run, not a median.

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const [dir, step_text, out_path, from_text, to_text] = process.argv.slice(2);
const step = Number(step_text);
const read = (p) => readFileSync(p, "utf8");

const core = read(join(dir, "math.js")) + "\n" + read(join(dir, "corner.js")) + "\n";
const raster_js = read(join(here, "../campfire/raster.js"));
const { frame, raster, raster_black, wasm_module, play, timeline, stinger_at } = new Function(
	core + raster_js + "\n" + read(join(dir, "wasm_convention.js")) +
	"\nreturn { frame, raster, raster_black, wasm_module, play, timeline, stinger_at };",
)();
// A second copy whose span_fill only counts the pixels it would blend.
const counter = new Function(
	core + raster_js + "\nvar BLENDED = 0;\nfunction span_fill(pixels, w, y, from, to) { var a = from < 0 ? 0 : from; var b = to > w ? w : to; if (b > a) BLENDED += b - a; }\n" +
	"return { frame, raster, reset: function () { BLENDED = 0; }, blended: function () { return BLENDED; } };",
)();

const base64 = read(join(dir, "kava_module.js")).match(/"([A-Za-z0-9+/=]+)"/)[1];
const bytes = Buffer.from(base64, "base64");
let said = "";
const scene = await wasm_module(bytes, (text) => { said += text; });

const W = 960;
const H = 540;
const S = play();
const out = new Uint8ClampedArray(W * H * 4);

function shot_of(t) {
	const tl = timeline(t);
	if (tl.shot !== "live") return tl.shot;
	// The live director's shots, on the players' clock.
	const pt = tl.story <= S.goal_at ? tl.story : tl.story < S.goal_at + S.hold ? S.goal_at : tl.story - S.hold;
	if (pt >= S.crowd_at) return "crowd";
	if (pt >= S.lineup.at - S.lineup.cut_before) return "front";
	let name = S.director[0][1];
	for (const d of S.director) if (pt >= d[0]) name = d[1];
	return name;
}

const times = [];
const from = from_text === undefined ? 0 : Number(from_text);
const to = to_text === undefined ? S.cycle : Number(to_text);
for (let t = from; t < to; t += step) times.push(Math.round(t * 1e4) / 1e4);

function timed(work) {
	const started = performance.now();
	work();
	return performance.now() - started;
}
for (const t of times.slice(0, 10)) {
	scene.draw(t, W, H, out);
	raster(frame(t), W, H, raster_black(W, H));
}

const rows = ["t\tshot\tstinger\tpolys\tblended_px\twasm_ms\tjs_raster_ms\tjs_frame_ms"];
for (const t of times) {
	const wasm_ms = timed(() => { if (!scene.draw(t, W, H, out)) throw new Error("trapped at " + t + ": " + said); });
	const black = raster_black(W, H);
	const js_ms = timed(() => raster(frame(t), W, H, black));
	let polys = null;
	const frame_ms = timed(() => { polys = frame(t); });
	counter.reset();
	counter.raster(counter.frame(t), W, H, null);
	const sting = stinger_at(timeline(t).wall);
	rows.push([t.toFixed(4), shot_of(t), sting >= 0 ? sting.toFixed(2) : "", polys.length, counter.blended(), wasm_ms.toFixed(1), js_ms.toFixed(1), frame_ms.toFixed(2)].join("\t"));
}
writeFileSync(out_path, rows.join("\n") + "\n");
console.log("cycle " + S.cycle.toFixed(3) + " s, live_length " + S.live_length.toFixed(3) + ", replay_length " + S.replay_length.toFixed(3) +
	", crowd shot from wall " + (S.crowd_at + S.hold - S.start).toFixed(3) + ", stinger 1 from " + (S.live_length - S.stinger / 2).toFixed(3));
console.log("replay_jank_frames: " + times.length + " samples to " + out_path);
