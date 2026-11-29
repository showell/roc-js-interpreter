// A still of the font's demo page in headless Chromium (tools/chromium.mjs),
// for a look at the glyphs without a browser of your own:
//
//   node canvas/font/shots.mjs OUT_DIR
//
// It is index.html at 960 by 540, saved as OUT_DIR/font.png, and a crop of
// its top left at four times the size, OUT_DIR/font-zoom.png, for the 12
// and 20 pixel rows; any exception the page throws is printed and fails the
// run.

import { mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withBrowser, tab, load, shot, evaluate, sleep } from "../../tools/chromium.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const [out] = process.argv.slice(2);
if (!out) {
	console.error("usage: node canvas/font/shots.mjs OUT_DIR");
	process.exit(2);
}
mkdirSync(resolve(out), { recursive: true });
let failed = false;
await withBrowser(async (link) => {
	const page = await tab(link, { width: 960, height: 540 });
	await load(link, page, pathToFileURL(join(here, "index.html")).href);
	await sleep(200);
	const file = join(resolve(out), "font.png");
	await shot(page, file);
	for (const e of page.thrown) { console.error("thrown: " + e); failed = true; }
	console.log(file);
	const zoom = await tab(link, { width: 960, height: 540 });
	await load(link, zoom, pathToFileURL(join(here, "index.html")).href);
	await sleep(200);
	await evaluate(zoom, "document.body.style.display = 'block'; document.getElementById('scene').style.width = '3840px'; document.getElementById('scene').style.imageRendering = 'pixelated';");
	await sleep(100);
	const zfile = join(resolve(out), "font-zoom.png");
	await shot(zoom, zfile);
	console.log(zfile);
});
process.exit(failed ? 1 : 0);
