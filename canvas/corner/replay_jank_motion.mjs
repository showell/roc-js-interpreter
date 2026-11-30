// How much the picture changes from one shown frame to the next, when the
// page shows a frame every STEP seconds of the broadcast's clock, in a few
// stretches of the cycle. Both pages' drivers (driver.js and kava_driver.js)
// step the clock the same way, `clock += min(1, interval)`, so at a given
// frame interval they show the same clock times; this asks what those times
// look like. Each pair of shown frames is filled by raster.js over
// corner.js's frame (the wasm module's picture is the same, byte for byte,
// as kava_page_check.mjs holds), and compared pixel by pixel.
//
//   node canvas/corner/replay_jank_motion.mjs DIR
//
// It also prints the crowd's hop as the 140 ms page samples it: each fan's
// lift is 0.3 * max(0, sin(11 t + 7 h)) metres (corner.js's emit_stand).

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const [dir] = process.argv.slice(2);
const read = (p) => readFileSync(p, "utf8");
const { frame, raster, raster_black, play } = new Function(
	read(join(dir, "math.js")) + "\n" + read(join(dir, "corner.js")) + "\n" + read(join(here, "../campfire/raster.js")) +
	"\nreturn { frame, raster, raster_black, play };",
)();
const W = 960;
const H = 540;
const S = play();
const crowd_wall = S.crowd_at + S.hold - S.start;
const sting_wall = S.live_length - S.stinger / 2;

const picture = (t) => raster(frame(t), W, H, raster_black(W, H));

// Mean absolute change a channel (0..255) over the picture, and the share
// of pixels that moved by more than 40 in some channel.
function change(a, b) {
	let sum = 0;
	let moved = 0;
	for (let i = 0; i < a.length; i += 4) {
		const dr = Math.abs(a[i] - b[i]);
		const dg = Math.abs(a[i + 1] - b[i + 1]);
		const db = Math.abs(a[i + 2] - b[i + 2]);
		sum += dr + dg + db;
		if (dr > 40 || dg > 40 || db > 40) moved++;
	}
	return { mean: sum / (3 * W * H), moved: moved / (W * H) };
}

const STRETCHES = [
	["walk-up (taker)", 1.0, 2.5],
	["kick, wide", 8.2, 9.7],
	["line-up (front)", 22.0, 23.5],
	["crowd, before stinger", crowd_wall + 0.2, crowd_wall + 1.7],
	["stinger", sting_wall, sting_wall + 1.1],
	["far side replay", 33.0, 34.5],
];
console.log("crowd shot from wall " + crowd_wall.toFixed(3) + " s, stinger " + sting_wall.toFixed(3) + " to " + (sting_wall + S.stinger).toFixed(3) + " s");
console.log("stretch\tstep_ms\tframes\tmean_change\tmoved_share");
for (const [name, from, to] of STRETCHES) {
	for (const step of [1 / 60, 0.14]) {
		let prev = picture(from);
		let n = 0;
		let mean = 0;
		let moved = 0;
		// At 1/60 s, a few pairs are enough to say how much a frame moves.
		const last = step < 0.1 ? from + 6 * step : to;
		for (let t = from + step; t <= last + 1e-9; t += step) {
			const now = picture(t);
			const c = change(prev, now);
			mean += c.mean;
			moved += c.moved;
			n++;
			prev = now;
		}
		console.log(name + "\t" + (step * 1000).toFixed(1) + "\t" + n + "\t" + (mean / n).toFixed(2) + "\t" + (100 * moved / n).toFixed(1) + "%");
	}
}

// The hop as sampled: phase advance a frame and frames a hop.
const OMEGA = 11;
for (const ms of [16.7, 140, 200, 286]) {
	const phase = OMEGA * ms / 1000;
	console.log("hop sampled every " + ms + " ms: " + (phase * 180 / Math.PI).toFixed(0) + " degrees of the hop a frame, " +
		(2 * Math.PI / phase).toFixed(1) + " frames a hop (period " + (2000 * Math.PI / OMEGA).toFixed(0) + " ms), up for " + (Math.PI / phase).toFixed(1) + " frames");
}
