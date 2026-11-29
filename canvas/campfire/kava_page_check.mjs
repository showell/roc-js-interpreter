// The all-KavaScript campfire (kava_scene.kava's module) held to campfire.js
// and raster.js, under node and in kava.html. kava_page_check.shale runs it
// after compiling the module:
//
//   node canvas/campfire/kava_page_check.mjs MODULE.wasm
//
// 1. It writes kava_module.js beside kava.html: the module as base64, so the
//    page opens from a file with no server.
// 2. It holds kava.html's scripts to the three the page may load
//    (wasm_convention.js, kava_module.js, kava_driver.js): no JavaScript
//    core or raster, so nothing on the page draws without wasm.
// 3. Through wasm_convention.js's `draw`, the page's own side of the calling
//    convention, it holds the module's buffer for a few t at 320x180 to
//    raster.js filling campfire.js's frame(t).
// 4. It times a frame at 960x600, the module's draw against campfire.js's
//    frame and raster.js's fill, after warm-up runs.
// 5. It opens kava.html in headless Chromium at 960 by 600, sets the clock
//    and pauses at a few t, and holds the canvas to the same. Anything the
//    page throws or prints to its error line fails the run.
// The last line is `kava_page_check: ...`, or it exits 1 saying what differed.

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withBrowser, tab, load, evaluate, sleep } from "../../tools/chromium.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const [module_path] = process.argv.slice(2);
if (!module_path) {
	console.error("usage: node canvas/campfire/kava_page_check.mjs MODULE.wasm");
	process.exit(2);
}
const bytes = readFileSync(module_path);
writeFileSync(join(here, "kava_module.js"), "// Written by kava_page_check.mjs from kava_scene.kava's module; not kept in git.\nvar KAVA_WASM_BASE64 = \"" + bytes.toString("base64") + "\";\n");

const read = (name) => readFileSync(join(here, name), "utf8");
let wrong = 0;

const scripts = [...read("kava.html").matchAll(/<script[^>]*src="([^"]+)"/g)].map((m) => m[1]);
const allowed = ["wasm_convention.js", "kava_module.js", "kava_driver.js"];
if (scripts.join(",") !== allowed.join(",") || /<script>/.test(read("kava.html"))) {
	console.log("FAIL kava.html loads " + scripts.join(", ") + ", not just " + allowed.join(", "));
	wrong++;
}

const { frame, raster, raster_black, wasm_module } = new Function(
	read("math.js") + "\n" + read("campfire.js") + "\n" + read("raster.js") + "\n" + read("wasm_convention.js") + "\nreturn { frame, raster, raster_black, wasm_module };",
)();

function fnv1a(pixels) {
	let h = 2166136261;
	for (let i = 0; i < pixels.length; i++) h = Math.imul(h ^ pixels[i], 16777619) >>> 0;
	return h >>> 0;
}
const hex = (h) => h.toString(16).padStart(8, "0");
const oracle = (t, w, h) => fnv1a(raster(frame(t, w, h), w, h, raster_black(w, h)));

let said = "";
const scene = await wasm_module(bytes, (text) => { said += text; });

const TIMES = [0, 12, 33.3];
for (const t of TIMES) {
	const out = new Uint8ClampedArray(320 * 180 * 4);
	if (!scene.draw(t, 320, 180, out)) throw new Error("the module trapped: " + said);
	const got = fnv1a(out);
	const want = oracle(t, 320, 180);
	if (got !== want) {
		console.log("FAIL t=" + t + " 320x180: wasm " + hex(got) + ", raster.js " + hex(want));
		wrong++;
	} else {
		console.log("t=" + t + " 320x180 fnv1a " + hex(got) + ", as raster.js over campfire.js");
	}
}

// The frame time at the page's size: each side makes frame(t)'s polygons
// and fills them into a buffer. The JS side fills a fresh plain array; the
// module clears its own buffer and the page copies it out into a
// Uint8ClampedArray, as kava.html does.
const W = 960;
const H = 600;
function median_ms(work) {
	for (let i = 0; i < 3; i++) work();
	const times = [];
	for (let i = 0; i < 9; i++) {
		const started = performance.now();
		work();
		times.push(performance.now() - started);
	}
	times.sort((a, b) => a - b);
	return times[4];
}
const out = new Uint8ClampedArray(W * H * 4);
const js_ms = median_ms(() => raster(frame(12, W, H), W, H, raster_black(W, H)));
const js_frame_ms = median_ms(() => frame(12, W, H));
const wasm_ms = median_ms(() => { if (!scene.draw(12, W, H, out)) throw new Error("trapped: " + said); });
console.log("frame time at " + W + "x" + H + " (t=12), median of 9: campfire.js + raster.js " + js_ms.toFixed(1) + " ms (frame alone " + js_frame_ms.toFixed(1) + " ms), wasm " + wasm_ms.toFixed(1) + " ms");

await withBrowser(async (link) => {
	const page = await tab(link, { width: W, height: H });
	await load(link, page, pathToFileURL(join(here, "kava.html")).href);
	const running = await evaluate(page, "document.getElementById('running').textContent");
	if (!running.includes(bytes.length.toLocaleString("en") + " bytes")) {
		console.log("FAIL the running line says " + JSON.stringify(running) + ", not the module's " + bytes.length + " bytes");
		wrong++;
	}
	for (const t of TIMES) {
		await evaluate(page, "paused = true; clock = " + t + "; ready = false;");
		for (let i = 0; i < 100 && !(await evaluate(page, "ready")); i++) await sleep(100);
		await sleep(300);
		const got = await evaluate(page, `(() => {
			const d = g.getImageData(0, 0, canvas.width, canvas.height).data;
			let h = 2166136261;
			for (let i = 0; i < d.length; i++) h = Math.imul(h ^ d[i], 16777619) >>> 0;
			return { h: h >>> 0, w: canvas.width, hh: canvas.height, clock };
		})()`);
		const want = oracle(got.clock, got.w, got.hh);
		if (got.h !== want) {
			console.log("FAIL page t=" + t + " " + got.w + "x" + got.hh + ": canvas " + hex(got.h) + ", raster.js " + hex(want));
			wrong++;
		} else {
			console.log("page t=" + t + " " + got.w + "x" + got.hh + " fnv1a " + hex(got.h) + ", as raster.js over campfire.js");
		}
	}
	const error_text = await evaluate(page, "document.getElementById('error').textContent");
	if (error_text !== "") { console.log("FAIL the page's error line: " + error_text); wrong++; }
	for (const e of page.thrown) { console.log("FAIL thrown: " + e); wrong++; }
	console.log("running line: " + running);
});

if (said !== "") { console.log("FAIL the module wrote: " + said); wrong++; }
if (wrong > 0) {
	console.log("kava_page_check: " + wrong + " differences");
	process.exit(1);
}
console.log("kava_page_check: kava_scene.kava's buffers are raster.js's over campfire.js's frames, under node and in kava.html at t=" + TIMES.join(", "));
