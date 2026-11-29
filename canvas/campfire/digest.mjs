// The digest of campfire.js's frames that campfire.kava's `main` prints:
// for each t, the polygon count and checksums of the coordinates, the
// colours and the order, each computed as campfire.kava computes it, so the
// two print the same lines exactly. canvas/campfire/kava_check.shale holds
// that.
//
//   node canvas/campfire/digest.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
// KavaScript's math (math.js) in front of the core, as the page loads them.
const source = readFileSync(join(here, "math.js"), "utf8") + "\n" + readFileSync(join(here, "campfire.js"), "utf8");
const { frame } = new Function(source + "\nreturn { frame };")();

function digest(t) {
	const polys = frame(t, 960, 600);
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

for (const t of [0, 0.75, 1.3, 8, 33.3, 61.7]) digest(t);
