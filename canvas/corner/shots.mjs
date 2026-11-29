// Stills of the corner kick page in headless Chromium (tools/chromium.mjs),
// one PNG a time, for a look at the play without a browser of your own:
//
//   node canvas/corner/shots.mjs OUT_DIR 0.8 2.55 4
//   node canvas/corner/shots.mjs OUT_DIR 390x844 0.8 2.55
//
// Each is index.html in a window of 960 by 600, or of the size given
// (WIDTHxHEIGHT, a phone's, say), with its clock set to T and paused
// (the page has no address parameters), saved as OUT_DIR/corner-T.png;
// any exception the page throws is printed and fails the run.

import { mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withBrowser, tab, load, shot, evaluate, sleep } from "../../tools/chromium.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const [out, ...rest] = process.argv.slice(2);
const sized = rest.length > 0 && /^\d+x\d+$/.test(rest[0]);
const [width, height] = sized ? rest[0].split("x").map(Number) : [960, 600];
const times = sized ? rest.slice(1) : rest;
if (!out || times.length === 0) {
	console.error("usage: node canvas/corner/shots.mjs OUT_DIR T...");
	process.exit(2);
}
mkdirSync(resolve(out), { recursive: true });
let failed = false;
await withBrowser(async (link) => {
	for (const t of times) {
		const page = await tab(link, { width, height });
		await load(link, page, pathToFileURL(join(here, "index.html")).href);
		await evaluate(page, "paused = true; clock = " + Number(t) + ";");
		await sleep(200);
		const file = join(resolve(out), "corner-" + width + "x" + height + "-" + t + ".png");
		await shot(page, file);
		for (const e of page.thrown) { console.error("thrown at t=" + t + ": " + e); failed = true; }
		console.log(file);
	}
});
process.exit(failed ? 1 : 0);
