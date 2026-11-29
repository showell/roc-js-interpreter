// The wasm raster held to raster.js, under node and in the wasm page.
// raster_wasm_check.shale runs it after compiling raster_wasm.kava:
//
//   node canvas/campfire/raster_wasm_check.mjs MODULE.wasm
//
// 1. It writes raster_wasm_module.js beside wasm.html: the module as base64,
//    so the page opens from a file with no server.
// 2. Through wasm_convention.js, the page's own side of the calling convention,
//    it prints raster_kava_oracle.mjs's report from the module's buffers
//    (the hand-worked cases, then two frames of campfire.js at 320x180),
//    each line held to raster.js's buffer for the same polygons.
// 3. It times a frame's fill at 960x600, wasm against raster.js, each over
//    the same polygons, after warm-up runs.
// 4. It opens wasm.html in headless Chromium at 960 by 600, sets the clock
//    and pauses at a few t, and holds the canvas's pixels to raster.js's
//    buffer for frame(t, 960, 600). Anything the page throws or prints to
//    its error line fails the run.
// The last line is `raster_wasm_check: ...`, or it exits 1 saying what differed.

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withBrowser, tab, load, evaluate, sleep } from "../../tools/chromium.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const [module_path] = process.argv.slice(2);
if (!module_path) {
	console.error("usage: node canvas/campfire/raster_wasm_check.mjs MODULE.wasm");
	process.exit(2);
}
const bytes = readFileSync(module_path);
writeFileSync(join(here, "raster_wasm_module.js"), "// Written by raster_wasm_check.mjs from raster_wasm.kava's module; not kept in git.\nvar RASTER_WASM_BASE64 = \"" + bytes.toString("base64") + "\";\n");

const read = (name) => readFileSync(join(here, name), "utf8");
const { frame, raster, raster_black, wasm_module } = new Function(
	read("math.js") + "\n" + read("campfire.js") + "\n" + read("raster.js") + "\n" + read("wasm_convention.js") + "\nreturn { frame, raster, raster_black, wasm_module };",
)();

function fnv1a(pixels) {
	let h = 2166136261;
	for (let i = 0; i < pixels.length; i++) h = Math.imul(h ^ pixels[i], 16777619) >>> 0;
	return h >>> 0;
}
const hex = (h) => h.toString(16).padStart(8, "0");

let said = "";
const wasm = await wasm_module(bytes, (text) => { said += text; });
let wrong = 0;

function wasm_buffer(polys, w, h) {
	const out = new Uint8ClampedArray(w * h * 4);
	if (!wasm.render(polys, w, h, out)) throw new Error("the wasm raster trapped: " + said);
	return out;
}

function hashed(name, polys, w, h) {
	const got = fnv1a(wasm_buffer(polys, w, h));
	const want = fnv1a(raster(polys, w, h, raster_black(w, h)));
	if (got !== want) {
		console.log("FAIL " + name + ": wasm " + hex(got) + ", raster.js " + hex(want));
		wrong++;
	}
	console.log(name + " fnv1a " + hex(got));
}

function poly(pts, r, g, b, a, add) {
	return { pts, r, g, b, a, add, layer: 2, depth: 0 };
}

const sq = [0, 0, 4, 0, 4, 4, 0, 4];
hashed("triangle", [poly([0, 0, 8, 0, 0, 8], 255, 255, 255, 1, 0)], 16, 16);
hashed("shared edge", [poly([0, 0, 8, 0, 0, 8], 100, 100, 100, 1, 1), poly([8, 0, 8, 8, 0, 8], 100, 100, 100, 1, 1)], 16, 16);
const four = [];
for (const n of ["once", "twice", "three times", "four times"]) {
	four.push(poly(sq, 200, 100, 50, 0.5, 1));
	hashed("additive " + n, four, 4, 4);
}
hashed("red over blue", [poly(sq, 0, 0, 255, 1, 0), poly(sq, 255, 0, 0, 0.5, 0)], 4, 4);
hashed("clipped", [poly([-10, 1, 3, 1, 3, 2, -10, 2], 255, 0, 0, 1, 0)], 4, 4);
for (const t of [0, 33.3]) {
	const polys = frame(t, 320, 180);
	hashed("t=" + t + " 320x180 polygons=" + polys.length, polys, 320, 180);
}

// The frame time at the page's size: each side fills the same polygons
// into a fresh buffer. raster.js fills a plain array; the wasm side's time
// includes writing the polygons into its memory and copying its buffer out
// into a Uint8ClampedArray, as the page does.
const W = 960;
const H = 600;
const polys = frame(12, W, H);
function median_ms(fill) {
	for (let i = 0; i < 3; i++) fill();
	const times = [];
	for (let i = 0; i < 9; i++) {
		const started = performance.now();
		fill();
		times.push(performance.now() - started);
	}
	times.sort((a, b) => a - b);
	return times[4];
}
const js_ms = median_ms(() => raster(polys, W, H, raster_black(W, H)));
const out = new Uint8ClampedArray(W * H * 4);
const wasm_ms = median_ms(() => { if (!wasm.render(polys, W, H, out)) throw new Error("trapped: " + said); });
console.log("frame time at " + W + "x" + H + " (t=12, " + polys.length + " polygons), median of 9: raster.js " + js_ms.toFixed(1) + " ms, wasm " + wasm_ms.toFixed(1) + " ms");

// The page, at a few t.
const TIMES = [0, 12, 33.3];
await withBrowser(async (link) => {
	const page = await tab(link, { width: W, height: H });
	await load(link, page, pathToFileURL(join(here, "wasm.html")).href);
	for (const t of TIMES) {
		await evaluate(page, "paused = true; clock = " + t + "; ready = false;");
		for (let i = 0; i < 50 && !(await evaluate(page, "ready")); i++) await sleep(100);
		await sleep(300);
		const got = await evaluate(page, `(() => {
			const d = g.getImageData(0, 0, canvas.width, canvas.height).data;
			let h = 2166136261;
			for (let i = 0; i < d.length; i++) h = Math.imul(h ^ d[i], 16777619) >>> 0;
			return { h: h >>> 0, w: canvas.width, hh: canvas.height, clock };
		})()`);
		const want = fnv1a(raster(frame(got.clock, got.w, got.hh), got.w, got.hh, raster_black(got.w, got.hh)));
		if (got.h !== want) {
			console.log("FAIL page t=" + t + " " + got.w + "x" + got.hh + ": canvas " + hex(got.h) + ", raster.js " + hex(want));
			wrong++;
		} else {
			console.log("page t=" + t + " " + got.w + "x" + got.hh + " fnv1a " + hex(got.h) + ", as raster.js");
		}
	}
	const error_text = await evaluate(page, "document.getElementById('error').textContent");
	if (error_text !== "") { console.log("FAIL the page's error line: " + error_text); wrong++; }
	for (const e of page.thrown) { console.log("FAIL thrown: " + e); wrong++; }
});

if (said !== "") { console.log("FAIL the module wrote: " + said); wrong++; }
if (wrong > 0) {
	console.log("raster_wasm_check: " + wrong + " differences");
	process.exit(1);
}
console.log("raster_wasm_check: the wasm raster's buffers are raster.js's, under node and in wasm.html at t=" + TIMES.join(", "));
