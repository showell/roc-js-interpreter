// Stills of the Eight Queens page in headless Chromium (tools/chromium.mjs),
// one PNG a time, for a look at the search without a browser of your own:
//
//   node canvas/queens/shots.mjs OUT_DIR 4.5 9.2 11
//
// Each is index.html at 960 by 600 with its clock set to T and paused
// (the page has no address parameters), saved as OUT_DIR/queens-T.png;
// any exception the page throws is printed and fails the run.

import { mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withBrowser, tab, load, shot, evaluate, sleep } from "../../tools/chromium.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const [out, ...times] = process.argv.slice(2);
if (!out || times.length === 0) {
	console.error("usage: node canvas/queens/shots.mjs OUT_DIR T...");
	process.exit(2);
}
mkdirSync(resolve(out), { recursive: true });
let failed = false;
await withBrowser(async (link) => {
	for (const t of times) {
		const page = await tab(link, { width: 960, height: 600 });
		await load(link, page, pathToFileURL(join(here, "index.html")).href);
		await evaluate(page, "paused = true; clock = " + Number(t) + ";");
		await sleep(200);
		const file = join(resolve(out), "queens-" + t + ".png");
		await shot(page, file);
		for (const e of page.thrown) { console.error("thrown at t=" + t + ": " + e); failed = true; }
		console.log(file);
	}
});
process.exit(failed ? 1 : 0);
