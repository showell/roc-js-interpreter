// The all-KavaScript corner kick (kava_scene.kava's module) held to
// corner.js and raster.js, under node and in kava.html, as
// canvas/campfire/kava_page_check.mjs holds the campfire's.
// kava_page_check.shale runs it after compiling the module:
//
//   node canvas/corner/kava_page_check.mjs MODULE.wasm
//
// 1. It writes kava_module.js beside kava.html: the module as base64, so the
//    page opens from a file with no server, and the KavaScript it was
//    compiled from, for the page's source view (../campfire/source_view.js).
// 2. It holds kava.html's scripts to those the page may load: the calling
//    convention, the module, the source view and the driver. The canvas,
//    the broadcast's graphics with it, is the module's: nothing in
//    JavaScript draws on it. (source_view.js shows the KavaScript; it draws
//    nothing.)
// 3. Through wasm_convention.js's `draw`, the page's own side of the calling
//    convention, it holds the module's buffer at 960 by 540 for a few t to
//    raster.js filling corner.js's frame(t).
//    Then it draws pairs of t in one stinger, in order, so the second of
//    each copies back the held picture the first made (kava_scene.kava's
//    `draw`), and holds the second's buffer to the same. Then it draws a
//    slow driver's frames, one every 140 ms through the first stinger, so
//    the replay's held picture is filled in slices on frames far apart,
//    and holds each frame's buffer to the same.
// 4. It times a frame at 960 by 540, the module's draw against corner.js's
//    frame and raster.js's fill, after warm-up runs.
// 5. It opens kava.html in headless Chromium at 960 by 540, sets the clock
//    and pauses at a few t, and holds the canvas to the same. Anything the
//    page throws or prints to its error line fails the run. Its source view
//    must open on corner.kava, saying it has no cost claims, pause the
//    animation, and close again.
// The last line is `kava_page_check: ...`, or it exits 1 saying what differed.

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withBrowser, tab, load, evaluate, sleep } from "../../tools/chromium.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repo_root = join(here, "..", "..");
const [module_path] = process.argv.slice(2);
if (!module_path) {
	console.error("usage: node canvas/corner/kava_page_check.mjs MODULE.wasm");
	process.exit(2);
}
const bytes = readFileSync(module_path);
// The module's source, in the order kava_page_check.shale joins it:
// font.kava up to its string functions, which the module leaves out
// (program.shale's font_for_wasm), scene.kava, and corner.kava without its closing
// `main();`. The view shows them with their comments, which the compile
// is handed without.
const font_cut = (text) => {
	const at = text.indexOf("\n// A string's UTF-16 code units");
	if (at < 0) throw new Error("kava/lib/font.kava no longer has its string functions last");
	return text.slice(0, at + 1);
};
const KAVA_SOURCE = [
	{ name: "math.kava", path: "../../kava/lib/math.kava" },
	{ name: "font.kava", path: "../../kava/lib/font.kava", cut: font_cut },
	{ name: "scene.kava", path: "../../kava/lib/scene.kava" },
	{ name: "corner.kava", path: "corner.kava", main: true },
	{ name: "raster.kava", path: "../campfire/raster.kava" },
	{ name: "kava_scene.kava", path: "kava_scene.kava" },
].map((f) => {
	const text = readFileSync(join(here, f.path), "utf8");
	return { name: f.name, repo: relative(repo_root, join(here, f.path)), main: f.main === true, text: f.cut ? f.cut(text) : text.replace(/\nmain\(\);\n$/, "\n") };
});
writeFileSync(join(here, "kava_module.js"), "// Written by kava_page_check.mjs from kava_scene.kava's module; not kept in git.\nvar KAVA_WASM_BASE64 = \"" + bytes.toString("base64") + "\";\nvar KAVA_SOURCE = " + JSON.stringify(KAVA_SOURCE) + ";\n");

const read = (name) => readFileSync(join(here, name), "utf8");
let wrong = 0;

const scripts = [...read("kava.html").matchAll(/<script[^>]*src="([^"]+)"/g)].map((m) => m[1]);
const allowed = ["../campfire/wasm_convention.js", "kava_module.js", "../campfire/source_view.js", "kava_driver.js"];
if (scripts.join(",") !== allowed.join(",") || /<script>/.test(read("kava.html"))) {
	console.log("FAIL kava.html loads " + scripts.join(", ") + ", not just " + allowed.join(", "));
	wrong++;
}

const { frame, raster, raster_black, wasm_module } = new Function(
	read("../campfire/math.js") + "\n" + read("../font/font.js") + "\n" + read("corner.js") + "\n" + read("../campfire/raster.js") + "\n" + read("../campfire/wasm_convention.js") + "\nreturn { frame, raster, raster_black, wasm_module };",
)();

function fnv1a(pixels) {
	let h = 2166136261;
	for (let i = 0; i < pixels.length; i++) h = Math.imul(h ^ pixels[i], 16777619) >>> 0;
	return h >>> 0;
}
const hex = (h) => h.toString(16).padStart(8, "0");
const W = 960;
const H = 540;
const oracle = (t) => fnv1a(raster(frame(t), W, H, raster_black(W, H)));

let said = "";
const scene = await wasm_module(bytes, (text) => { said += text; });

// The walk-up, the header, the line-up, and the first replay.
const TIMES = [2.55, 7.1, 20, 31.5];
for (const t of TIMES) {
	const out = new Uint8ClampedArray(W * H * 4);
	if (!scene.draw(t, W, H, out)) throw new Error("the module trapped: " + said);
	const got = fnv1a(out);
	const want = oracle(t);
	if (got !== want) {
		console.log("FAIL t=" + t + " " + W + "x" + H + ": wasm " + hex(got) + ", raster.js " + hex(want));
		wrong++;
	} else {
		console.log("t=" + t + " " + W + "x" + H + " fnv1a " + hex(got) + ", as raster.js over corner.js");
	}
}

// The held picture's copy-back: each pair's first t, inside a stinger,
// fills its held scene, and the second, under the same hold, copies it
// back and fills only the bands and the graphics over it. The second pair
// fills the replay's held scene under the navy band, before the cut, and
// copies it back after the cut.
const PAIRS = [[31.0, 31.1], [31.22, 31.3]];
for (const [first, second] of PAIRS) {
	const out = new Uint8ClampedArray(W * H * 4);
	if (!scene.draw(first, W, H, out) || !scene.draw(second, W, H, out)) throw new Error("the module trapped: " + said);
	const got = fnv1a(out);
	const want = oracle(second);
	if (got !== want) {
		console.log("FAIL t=" + second + " after t=" + first + ", the held picture copied back: wasm " + hex(got) + ", raster.js " + hex(want));
		wrong++;
	} else {
		console.log("t=" + second + " after t=" + first + ", the held picture copied back: fnv1a " + hex(got) + ", as raster.js over corner.js");
	}
}

// A slow driver's frames through the first stinger, one every 140 ms, as
// the page draws at on a slow screen: the copy-back frames fill the
// replay's held scene a slice at a time, a frame catching up the slices
// it skipped, and the first frame under the navy fills the rest and keeps
// it. Each frame's buffer must be raster.js's all the same.
{
	const out = new Uint8ClampedArray(W * H * 4);
	let held = 0;
	for (let k = 0; k <= 10; k++) {
		const t = Math.round((30.62 + 0.14 * k) * 100) / 100;
		if (!scene.draw(t, W, H, out)) throw new Error("the module trapped: " + said);
		const got = fnv1a(out);
		const want = oracle(t);
		if (got !== want) {
			console.log("FAIL t=" + t + " in a slow driver's run through the stinger: wasm " + hex(got) + ", raster.js " + hex(want));
			wrong++;
		} else held++;
	}
	console.log("a slow driver's run, t=30.62 to 32.02 every 0.14: " + held + " of 11 frames as raster.js over corner.js");
}

// The frame time at the page's size: each side makes frame(t)'s polygons
// and fills them into a buffer.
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
const js_ms = median_ms(() => raster(frame(7.1), W, H, raster_black(W, H)));
const js_frame_ms = median_ms(() => frame(7.1));
const wasm_ms = median_ms(() => { if (!scene.draw(7.1, W, H, out)) throw new Error("trapped: " + said); });
console.log("frame time at " + W + "x" + H + " (t=7.1), median of 9: corner.js + raster.js " + js_ms.toFixed(1) + " ms (frame alone " + js_frame_ms.toFixed(1) + " ms), wasm " + wasm_ms.toFixed(1) + " ms");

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
			return { h: h >>> 0, clock };
		})()`);
		const want = oracle(got.clock);
		if (got.h !== want) {
			console.log("FAIL page t=" + t + ": canvas " + hex(got.h) + ", raster.js " + hex(want));
			wrong++;
		} else {
			console.log("page t=" + t + " fnv1a " + hex(got.h) + ", as raster.js over corner.js");
		}
	}
	// The source view: the link opens it on corner.kava, which names no
	// cost claim, the animation paused behind it; raster.kava names its
	// one, and its link marks the line; the button closes the view and the
	// animation runs again.
	await evaluate(page, "paused = false;");
	const source = await evaluate(page, `(() => {
		document.getElementById("source-link").click();
		const v = document.getElementById("source-view");
		const file = (name) => [...v.querySelectorAll(".files button")].find((b) => b.textContent === name);
		const r = { shown: v.style.display !== "none", paused_open: paused,
			files: [...v.querySelectorAll(".files button")].map((b) => b.textContent).join(","),
			on: v.querySelector(".files button.on").textContent,
			claims_line: v.querySelector(".claims").textContent,
			lines: v.querySelectorAll("pre .ln").length };
		file("raster.kava").click();
		r.raster_claims = [...v.querySelectorAll(".claims a")].map((a) => a.textContent);
		v.querySelector(".claims a").click();
		r.here = v.querySelectorAll("pre .ln.claim.here").length;
		file("corner.kava").click();
		v.querySelector("header button").click();
		r.closed = v.style.display === "none";
		r.paused_after = paused;
		return r;
	})()`);
	const want_lines = read("corner.kava").replace(/\nmain\(\);\n$/, "\n").split("\n").length;
	if (!source.shown || !source.paused_open || !source.closed || source.paused_after || source.files !== "math.kava,font.kava,scene.kava,corner.kava,raster.kava,kava_scene.kava" || source.on !== "corner.kava" || source.lines !== want_lines || source.claims_line !== "No cost claims in corner.kava." || source.raster_claims.length !== 1 || !source.raster_claims[0].startsWith("span_fill: cost linear(") || source.here !== 1) {
		console.log("FAIL the source view: " + JSON.stringify(source));
		wrong++;
	} else {
		console.log("the source view: " + source.files + "; corner.kava's " + source.lines + " lines, no cost claims; raster.kava's " + source.raster_claims.join(", ") + "; closing it runs the animation again");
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
console.log("kava_page_check: kava_scene.kava's buffers are raster.js's over corner.js's frames, under node and in kava.html at t=" + TIMES.join(", "));
