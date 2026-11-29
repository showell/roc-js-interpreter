// The digest of the font's demo from font.js and demo.js, the scripts the
// page runs (kava's strip of kava/lib/font.kava and canvas/font/demo.kava),
// computed as canvas/font/digest.kava computes it, so the two print the
// same lines exactly. canvas/font/kava_check.shale holds that.
//
//   node canvas/font/digest.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
const source = readFileSync(join(here, "font.js"), "utf8") + "\n" + readFileSync(join(here, "demo.js"), "utf8");
const { font_demo, font_width, font_faults } = new Function(source + "\nreturn { font_demo, font_width, font_faults };")();

const polys = font_demo();
let coords = 0;
let points = 0;
let colours = 0;
let order = 0;
let at = 0;
for (const p of polys) {
	for (const v of p.pts) {
		coords += v;
		points += 1;
	}
	colours += p.r + 3 * p.g + 7 * p.b + 11 * p.a + 13 * p.add;
	at++;
	order += at * (p.layer + p.depth);
}
console.log("polygons=" + polys.length + " points=" + points / 2 + " coords=" + Math.round(coords * 1000) + " colours=" + Math.round(colours * 1000) + " order=" + Math.round(order) + " faults=" + font_faults());
console.log("width ROC=" + Math.round(font_width("ROC", 11, 0.055) * 1000) + " 91:23=" + Math.round(font_width("91:23", 11, 0.055) * 1000) + " GOAL=" + Math.round(font_width("GOALLLLLL!", 60, 0.03) * 1000));
