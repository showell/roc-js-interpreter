// Stills of the campfire page in headless Chromium (tools/chromium.mjs), one
// PNG a time, for a look at the scene without a browser of your own:
//
//   node canvas/campfire/shots.mjs OUT_DIR 0 2.6 20
//
// Each is index.html?t=T at 960 by 600, saved as OUT_DIR/campfire-T.png;
// any exception the page throws is printed and fails the run.

import { mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withBrowser, tab, load, shot } from "../../tools/chromium.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const [out, ...times] = process.argv.slice(2);
if (!out || times.length === 0) {
	console.error("usage: node canvas/campfire/shots.mjs OUT_DIR T...");
	process.exit(2);
}
mkdirSync(resolve(out), { recursive: true });
let failed = false;
await withBrowser(async (link) => {
	for (const t of times) {
		const page = await tab(link, { width: 960, height: 600 });
		await load(link, page, pathToFileURL(join(here, "index.html")).href + "?t=" + t);
		const file = join(resolve(out), "campfire-" + t + ".png");
		await shot(page, file);
		for (const e of page.thrown) { console.error("thrown at t=" + t + ": " + e); failed = true; }
		console.log(file);
	}
});
process.exit(failed ? 1 : 0);
