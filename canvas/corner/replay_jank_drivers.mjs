// Which broadcast times each page shows across the end of the live play and
// the first stinger, simulated. Both drivers (driver.js and kava_driver.js)
// step alike: each animation frame, clock += min(1, time since the last
// frame), then draw at that clock. A frame's interval is its draw's cost
// rounded up to the next 1/60 s vsync.
//
// - The JS page: corner.js's frame plus the browser's canvas fill, under a
//   vsync, so every interval is 1/60 s.
// - The KS page: the wasm draw's cost, from a line fitted to
//   replay_jank_repeat.mjs's least times on this box (115 ms + 0.1875 ms a
//   thousand blended pixels at 1.2M and 2.8M pixels), scaled so a frame of
//   1.2M pixels costs 140 ms, the page's average on the watcher's screen.
//   The blended pixels at each time come from replay_jank_stretch.tsv.
//
//   node canvas/corner/replay_jank_drivers.mjs STRETCH.tsv FROM TO

import { readFileSync } from "node:fs";

const [tsv, from_text, to_text] = process.argv.slice(2);
const rows = readFileSync(tsv, "utf8").trim().split("\n").slice(1).map((l) => l.split("\t"));
const samples = rows.map((r) => ({ t: Number(r[0]), shot: r[1], sting: r[2], px: Number(r[4]) }));
const at = (t) => {
	let best = samples[0];
	for (const s of samples) if (Math.abs(s.t - t) < Math.abs(best.t - t)) best = s;
	return best;
};
const scale = 140 / (115 + 0.1875e-3 * 1.2e6);
const ks_cost = (px) => scale * (115 + 0.1875e-3 * px);
const vsync = 1000 / 60;
const rounded = (ms) => Math.ceil(ms / vsync - 1e-9) * vsync;

function run(name, cost_of) {
	let clock = Number(from_text);
	const to = Number(to_text);
	const shown = [];
	while (clock < to) {
		const s = at(clock);
		const interval = rounded(cost_of(s));
		shown.push({ clock, shot: s.shot, sting: s.sting, interval });
		clock += Math.min(1, interval / 1000);
	}
	console.log(name + ": " + shown.length + " frames from " + from_text + " to " + to_text);
	if (shown.length <= 40) {
		for (const f of shown) console.log("  t " + f.clock.toFixed(3) + "  " + f.shot + (f.sting ? " stinger u=" + f.sting : "") + "  next frame after " + f.interval.toFixed(0) + " ms");
	}
	const sting = shown.filter((f) => f.sting !== "");
	console.log("  stinger frames: " + sting.length + ", intervals " + sting.map((f) => f.interval.toFixed(0)).join(" "));
}
run("JS page (vsync, 1/60 s)", () => 1);
run("KS page (wasm, 140 ms at 1.2M px)", (s) => ks_cost(s.px));
