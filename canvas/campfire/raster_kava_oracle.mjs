// The report raster.kava prints, computed by raster.js over campfire.js's
// frames under node: raster_kava_check.shale holds the typed port to it,
// line for line. The cases are raster_check.mjs's hand-worked ones; each
// line is a buffer's FNV-1a hash, as raster_check.mjs computes it.
//
//   node canvas/campfire/raster_kava_oracle.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
// KavaScript's math (math.js) in front of the core, as the page loads them.
const core = readFileSync(join(here, "math.js"), "utf8") + "\n" + readFileSync(join(here, "campfire.js"), "utf8");
const fill = readFileSync(join(here, "raster.js"), "utf8");
const { frame, raster, raster_black } = new Function(core + "\n" + fill + "\nreturn { frame, raster, raster_black };")();

function fnv1a(pixels) {
	let h = 2166136261;
	for (let i = 0; i < pixels.length; i++) h = Math.imul(h ^ pixels[i], 16777619) >>> 0;
	return h >>> 0;
}

function poly(pts, r, g, b, a, add) {
	return { pts, r, g, b, a, add, layer: 2, depth: 0 };
}

function hashed(name, polys, w, h) {
	return name + " fnv1a " + fnv1a(raster(polys, w, h, raster_black(w, h))).toString(16).padStart(8, "0");
}

const sq = [0, 0, 4, 0, 4, 4, 0, 4];
console.log(hashed("triangle", [poly([0, 0, 8, 0, 0, 8], 255, 255, 255, 1, 0)], 16, 16));
console.log(hashed("shared edge", [poly([0, 0, 8, 0, 0, 8], 100, 100, 100, 1, 1), poly([8, 0, 8, 8, 0, 8], 100, 100, 100, 1, 1)], 16, 16));
const four = [];
for (const n of ["once", "twice", "three times", "four times"]) {
	four.push(poly(sq, 200, 100, 50, 0.5, 1));
	console.log(hashed("additive " + n, four, 4, 4));
}
console.log(hashed("red over blue", [poly(sq, 0, 0, 255, 1, 0), poly(sq, 255, 0, 0, 0.5, 0)], 4, 4));
console.log(hashed("clipped", [poly([-10, 1, 3, 1, 3, 2, -10, 2], 255, 0, 0, 1, 0)], 4, 4));
for (const t of [0, 33.3]) {
	const polys = frame(t, 320, 180);
	console.log(hashed("t=" + t + " 320x180 polygons=" + polys.length, polys, 320, 180));
}
