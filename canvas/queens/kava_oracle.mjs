// What queens.kava's `main` prints, printed of queens.js: at each t, every
// polygon of the frame at two screen sizes, a line each, then the hud, the
// strip and the ledger, written out field by field as queens.kava writes
// them, so canvas/queens/kava_check.shale can hold the typed port to
// queens.js line for line.
//
//   node canvas/queens/kava_oracle.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
// KavaScript's math (the campfire's math.js) in front of the core, as the
// page loads them.
const source = readFileSync(join(here, "../campfire/math.js"), "utf8") + "\n" + readFileSync(join(here, "queens.js"), "utf8");
const { frame, hud, strip, ledger } = new Function(source + "\nreturn { frame, hud, strip, ledger };")();

function poly_text(p) {
	return p.pts.join(",") + " " + p.r + " " + p.g + " " + p.b + " " + p.a + " " + p.add + " " + p.layer + " " + p.depth;
}

function hud_text(h) {
	const strap = h.strap.title + "|" + h.strap.line + "|" + h.strap.alpha;
	return "hud " + h.solutions + " " + h.of + " " + h.backtracks + " " + h.dead_ends + " " + h.speed + " " + h.fast + " " + h.caption + "|" + h.caption_alpha + "|" + strap;
}

function strip_text(s) {
	let states = "";
	for (const c of s.cells) states = states + " " + c.text + ":" + c.state;
	return "strip " + s.text + "|" + states;
}

function ledger_text(l) {
	let said = "ledger " + l.header + "|" + l.flash + "|" + l.colour;
	for (const one of l.lines) said = said + "|" + one.number + ":" + one.groups.join("") + ":" + one.text;
	return said;
}

const times = [0, 2, 5, 9, 14, 21, 30, 38, 41, 44, 47, 52, 58, 66, 70, 75, 90, 110, 130, 170, 175.5, 200];
for (const t of times) {
	console.log("t=" + t);
	for (const q of frame(t, 960, 600)) console.log(poly_text(q));
	for (const q of frame(t, 400, 800)) console.log(poly_text(q));
	console.log(hud_text(hud(t)));
	console.log(strip_text(strip(t)));
	console.log(ledger_text(ledger(t)));
}
