// Queens' wasm module, through the page's own side (queens_wasm.js), held
// to queens.js, under node and in wasm.html. queens_wasm_check.shale runs
// it after compiling queens_wasm.kava:
//
//   node canvas/queens/queens_wasm_check.mjs MODULE.wasm
//
// 1. It writes queens_wasm_module.js beside wasm.html: the module as
//    base64, so the page opens from a file with no server.
// 2. At each of kava_oracle.mjs's values of t, the module's frame (at
//    960x600 and 400x800), hud, strip, ledger and layout must be queens.js's
//    exactly, as JSON (a polygon's layer and depth aside: they are queens.js's
//    painter's order, which the stream is already in).
// 3. It opens index.html (queens.js) and wasm.html (the module) in headless
//    Chromium at 960 by 600, pauses each at a few t, and holds wasm.html's
//    canvas pixels and its strip, counters, caption and strap to
//    index.html's. Anything wasm.html throws or prints to its error line
//    fails the run.
// The last line is `queens_wasm_check: ...`, or it exits 1 saying what differed.

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withBrowser, tab, load, evaluate, sleep } from "../../tools/chromium.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const [module_path] = process.argv.slice(2);
if (!module_path) {
	console.error("usage: node canvas/queens/queens_wasm_check.mjs MODULE.wasm");
	process.exit(2);
}
const bytes = readFileSync(module_path);
writeFileSync(join(here, "queens_wasm_module.js"), "// Written by queens_wasm_check.mjs from queens_wasm.kava's module; not kept in git.\nvar QUEENS_WASM_BASE64 = \"" + bytes.toString("base64") + "\";\n");

const read = (name) => readFileSync(join(here, name), "utf8");
const js = new Function(read("../campfire/math.js") + "\n" + read("queens.js") + "\nreturn { frame, hud, strip, ledger, layout };")();
const { queens_wasm } = new Function(read("queens_wasm.js") + "\nreturn { queens_wasm };")();

let said = "";
const wasm = await queens_wasm(bytes, (text) => { said += text; });
// The module's own run says its warm-up line, `queens: ...`; anything else
// it writes is a trap's message.
const unsaid = () => said.split("\n").filter((l) => l !== "" && !l.startsWith("queens: ")).join("\n");
let wrong = 0;
let compared = 0;

const shown = (polys) => JSON.stringify(polys.map((p) => ({ pts: p.pts, r: p.r, g: p.g, b: p.b, a: p.a, add: p.add })));
function same(what, want, got) {
	compared++;
	if (want !== got) {
		let at = 0;
		while (at < want.length && want[at] === got[at]) at++;
		console.log("FAIL " + what + ": queens.js " + want.slice(Math.max(0, at - 40), at + 80) + "\n  the module " + got.slice(Math.max(0, at - 40), at + 80));
		wrong++;
	}
}

const TIMES = [0, 2, 5, 9, 14, 21, 30, 38, 41, 44, 47, 52, 58, 66, 70, 75, 90, 110, 130, 170, 175.5, 200];
for (const t of TIMES) {
	for (const [w, h] of [[960, 600], [400, 800]]) {
		same("frame(" + t + ", " + w + ", " + h + ")", shown(js.frame(t, w, h)), shown(wasm.frame(t, w, h)));
		same("layout(" + w + ", " + h + ")", JSON.stringify(js.layout(w, h, 8)), JSON.stringify(wasm.layout(w, h, 8)));
	}
	same("hud(" + t + ")", JSON.stringify(js.hud(t)), JSON.stringify(wasm.hud(t)));
	same("strip(" + t + ")", JSON.stringify(js.strip(t)), JSON.stringify(wasm.strip(t)));
	same("ledger(" + t + ")", JSON.stringify(js.ledger(t)), JSON.stringify(wasm.ledger(t)));
}
console.log("the module's answers are queens.js's: " + (compared - wrong) + " of " + compared + " at " + TIMES.length + " values of t");

// The two pages, at a few t: the canvas's pixels and the text over it.
const PAGE_TIMES = [5, 44, 75];
const look = `(() => {
	const d = g.getImageData(0, 0, canvas.width, canvas.height).data;
	let h = 2166136261;
	for (let i = 0; i < d.length; i++) h = Math.imul(h ^ d[i], 16777619) >>> 0;
	const text = (id) => document.getElementById(id).textContent;
	return { h: h >>> 0, words: [text("strip"), text("solutions"), text("backtracks"), text("speed"), text("caption"), text("strap-title"), text("strap-line"), document.getElementById("ledger-list").children.length].join(" | ") };
})()`;
await withBrowser(async (link) => {
	const seen = {};
	for (const name of ["index.html", "wasm.html"]) {
		const page = await tab(link, { width: 960, height: 600 });
		await load(link, page, pathToFileURL(join(here, name)).href);
		for (let i = 0; i < 100 && !(await evaluate(page, "typeof tick === 'function'")); i++) await sleep(100);
		seen[name] = [];
		for (const t of PAGE_TIMES) {
			await evaluate(page, "paused = true; clock = " + t + ";");
			await sleep(400);
			seen[name].push(await evaluate(page, look));
		}
		if (name === "wasm.html") {
			const error_text = await evaluate(page, "document.getElementById('error').textContent");
			if (error_text !== "") { console.log("FAIL wasm.html's error line: " + error_text); wrong++; }
			for (const e of page.thrown) { console.log("FAIL wasm.html threw: " + e); wrong++; }
		}
	}
	PAGE_TIMES.forEach((t, i) => {
		const want = seen["index.html"][i];
		const got = seen["wasm.html"][i];
		if (want.h !== got.h || want.words !== got.words) {
			console.log("FAIL page t=" + t + ": index.html " + want.h.toString(16) + " " + want.words + "\n  wasm.html " + got.h.toString(16) + " " + got.words);
			wrong++;
		} else {
			console.log("page t=" + t + ": wasm.html's canvas and text are index.html's (" + want.h.toString(16) + ")");
		}
	});
});

if (unsaid() !== "") { console.log("FAIL the module wrote: " + unsaid()); wrong++; }
if (wrong > 0) {
	console.log("queens_wasm_check: " + wrong + " differences");
	process.exit(1);
}
console.log("queens_wasm_check: the module answers what queens.js answers, and wasm.html shows what index.html shows at t=" + PAGE_TIMES.join(", "));
