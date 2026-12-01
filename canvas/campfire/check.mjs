// Runs the campfire's pure core (campfire.js) under node for a few frames
// and holds its invariants: a polygon count in range, every number finite,
// colours in range, painter's order kept, the stoke's shower showing, and
// the same t giving the same frame. Prints one line a check, then
// `check: N of N passed`; exits 1 on any failure.
//
//   node canvas/campfire/check.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
// The core's top-level functions, as the browser's classic script makes
// them globals; a function scope keeps them fast (a vm context's globals
// are slow to reach).
// KavaScript's math (math.js) in front of the core, as the page loads them.
const source = readFileSync(join(here, "math.js"), "utf8") + "\n" + readFileSync(join(here, "campfire.js"), "utf8");
const { frame, particles_at, campfire_state } = new Function(source + "\nreturn { frame, particles_at, campfire_state };")();

const W = 960;
const H = 600;
const times = [0, 0.75, 1.3, 7.2 + 0.8, 14.4 + 1.9, 33.3, 61.7, 300.05];
let passed = 0;
let total = 0;
function check(name, ok, detail) {
	total++;
	if (ok) passed++;
	console.log((ok ? "PASS " : "FAIL ") + name + (detail ? ": " + detail : ""));
}

const frames = [];
for (const t of times) frames.push(frame(t, W, H));

const counts = frames.map((f) => f.length);
check("polygon count in range", counts.every((n) => n > 800 && n < 20000), counts.join(" "));

let bad = 0;
for (const f of frames) {
	for (const p of f) {
		const nums = [...p.pts, p.r, p.g, p.b, p.a, p.depth, p.layer, p.add];
		if (!nums.every(Number.isFinite)) bad++;
		else if (p.pts.length < 6 || p.pts.length % 2 !== 0) bad++;
		else if ([p.r, p.g, p.b].some((c) => c < 0 || c > 255 || c !== Math.round(c))) bad++;
		else if (p.a < 0 || p.a > 1 || (p.add !== 0 && p.add !== 1)) bad++;
	}
}
check("every coordinate finite, every colour in range", bad === 0, bad + " bad polygons");

let unordered = 0;
for (const f of frames) {
	for (let i = 1; i < f.length; i++) {
		const a = f[i - 1];
		const b = f[i];
		if (a.layer > b.layer || (a.layer === b.layer && a.depth < b.depth)) unordered++;
	}
}
check("painter's order: layers rising, far before near", unordered === 0, unordered + " out of order");

// The second pass, warm, is the one timed. The frame's cost is timed in
// CPU, not wall time: on a busy machine the wall clock counts other
// programs' turns too.
const started = process.cpuUsage();
const repeated = times.map((t) => frame(t, W, H));
const spent = process.cpuUsage(started);
const ms = (spent.user + spent.system) / 1000 / times.length;
const again = repeated.map((f) => JSON.stringify(f));
check("deterministic: the same t gives the same frame", again.every((s, i) => s === JSON.stringify(frames[i])));

const quiet = particles_at(0.5).length;
const stoked = particles_at(0.75 + 0.2).length;
check("the stoke's blow throws a shower of sparks", stoked > quiet + 50, "particles " + quiet + " at rest, " + stoked + " after the blow");

const heats = [];
for (let i = 0; i < 720; i++) heats.push(campfire_state(i * 0.01).heat);
check("the fire flickers about 1 and flares at the stoke",
	heats.every((h) => h > 0.7 && h < 2.3) && heats.some((h) => h < 0.95) && heats.some((h) => h > 1.7));

const lit = frames[0].filter((p) => p.add === 1).length;
check("the fire's particles are drawn", lit > 20, lit + " additive polygons at t=0");

check("a frame is under 25 ms at 960 by 600", ms < 25, ms.toFixed(1) + " ms of CPU a frame under node");

console.log("check: " + passed + " of " + total + " passed");
process.exit(passed === total ? 0 : 1);
