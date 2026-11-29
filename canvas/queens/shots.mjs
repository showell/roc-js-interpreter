// Stills of the Eight Queens page in headless Chromium (tools/chromium.mjs),
// one PNG a time, for a look at the search without a browser of your own:
//
//   node canvas/queens/shots.mjs OUT_DIR 4.5 9.2 11
//
// Each is a page with its clock set to T and paused (the page has no
// address parameters), index.html and wasm.html alike, in three windows: a
// short wide one, 1440 by 760 and 1280 by 600, and a normal one, 1440 by
// 900, saved as OUT_DIR/queens-PAGE-T-WxH.png. Any exception a page throws
// is printed and fails the run. wasm.html needs queens_wasm_module.js beside
// it (queens_wasm_check.shale writes it).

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
		for (const [name, html] of [["js", "index.html"], ["wasm", "wasm.html"]]) for (const [width, height] of [[1440, 760], [1280, 600], [1440, 900]]) {
			const page = await tab(link, { width, height });
			await load(link, page, pathToFileURL(join(here, html)).href);
			for (let i = 0; i < 50 && !(await evaluate(page, "typeof tick === 'function'")); i++) await sleep(100);
			await evaluate(page, "paused = true; clock = " + Number(t) + ";");
			await sleep(400);
			const file = join(resolve(out), "queens-" + name + "-" + t + "-" + width + "x" + height + ".png");
			await shot(page, file);
			for (const e of page.thrown) { console.error("thrown at t=" + t + ": " + e); failed = true; }
			console.log(file);
		}
	}
});
process.exit(failed ? 1 : 0);
