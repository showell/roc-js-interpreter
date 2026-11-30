// The digest of corner.js's frames, each on the fixed 960 by 540 picture, as canvas/campfire/digest.mjs takes the
// campfire's: for each t, the polygon count and checksums of the
// coordinates, the colours and the order. The typed port, corner.kava, is
// held to these lines exactly (canvas/corner/kava_check.shale), and so is
// corner.js across its rewrites.
//
//   node canvas/corner/digest.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
// KavaScript's math (canvas/campfire/math.js) in front of the core, as the
// page loads them.
const source = readFileSync(join(here, "../campfire/math.js"), "utf8") + "\n" + readFileSync(join(here, "../font/font.js"), "utf8") + "\n" + readFileSync(join(here, "corner.js"), "utf8");
const { frame } = new Function(source + "\nreturn { frame };")();

function digest(t) {
	const polys = frame(t);
	let coords = 0;
	let colours = 0;
	let order = 0;
	let at = 0;
	for (const p of polys) {
		for (const v of p.pts) coords += v;
		colours += p.r + 3 * p.g + 7 * p.b + 11 * p.a + 13 * p.add;
		at++;
		order += at * (p.layer + p.depth);
	}
	console.log("t=" + t + " polygons=" + polys.length + " coords=" + Math.round(coords * 1000) + " colours=" + Math.round(colours * 1000) + " order=" + Math.round(order));
}

// The walk-up, the jostle, the kick, the flight, the header, the goal, the
// celebration, the line, GOAL, the fans, and each replay.
for (const t of [0, 0.9, 2.55, 4.2, 5.6, 6.4, 7.1, 9.5, 14, 20, 26.3, 28.6, 31.22, 31.5, 36, 44]) digest(t);
