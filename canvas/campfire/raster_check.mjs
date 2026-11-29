// Checks the reference rasterizer (raster.js) under node: a few exact unit
// cases worked out by hand, then whole frames of campfire.js at 320 by 180,
// each printed with its hash and held to the same hash on a second render.
// The hash is FNV-1a over the buffer's bytes, 32 bits: start at 2166136261,
// and for each byte, xor it in and multiply by 16777619, mod 2^32. Then the
// time a raster takes at 320x180 and 1280x720. One line a check, then
// `raster check: N of N passed`; exits 1 on any failure.
//
//   node canvas/campfire/raster_check.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
// KavaScript's math (math.js) in front of the core, as the page loads them.
const core = readFileSync(join(here, "math.js"), "utf8") + "\n" + readFileSync(join(here, "campfire.js"), "utf8");
const fill = readFileSync(join(here, "raster.js"), "utf8");
const { frame, raster, raster_black } = new Function(core + "\n" + fill + "\nreturn { frame, raster, raster_black };")();

let passed = 0;
let total = 0;
function check(name, ok, detail) {
	total++;
	if (ok) passed++;
	console.log((ok ? "PASS " : "FAIL ") + name + (detail ? ": " + detail : ""));
}

function fnv1a(pixels) {
	let h = 2166136261;
	for (let i = 0; i < pixels.length; i++) h = Math.imul(h ^ pixels[i], 16777619) >>> 0;
	return h >>> 0;
}

function poly(pts, r, g, b, a, add) {
	return { pts, r, g, b, a, add, layer: 2, depth: 0 };
}

function pixel(pixels, w, x, y) {
	const i = 4 * (y * w + x);
	return [pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]];
}

// ── Unit cases ──

// The triangle (0,0) (8,0) (0,8), opaque. A pixel's center (x+1/2, y+1/2)
// is inside when x + y + 1 < 8; on the hypotenuse (x + y = 7) it lies on a
// right edge, which is out. So rows 0..6 hold 7, 6, ..., 1 pixels: 28.
{
	const px = raster([poly([0, 0, 8, 0, 0, 8], 255, 255, 255, 1, 0)], 16, 16, raster_black(16, 16));
	let lit = 0;
	for (let i = 0; i < px.length; i += 4) if (px[i] === 255) lit++;
	check("an opaque triangle covers exactly its 28 pixel centers", lit === 28, lit + " covered");
}

// Its other half, (8,0) (8,8) (0,8), takes the 36 left over, added on top:
// every pixel of the 8x8 square is filled once, none twice, none missed.
{
	const two = [poly([0, 0, 8, 0, 0, 8], 100, 100, 100, 1, 1), poly([8, 0, 8, 8, 0, 8], 100, 100, 100, 1, 1)];
	const px = raster(two, 16, 16, raster_black(16, 16));
	let once = 0, other = 0;
	for (let y = 0; y < 16; y++) for (let x = 0; x < 16; x++) {
		const v = px[4 * (y * 16 + x)];
		if (x < 8 && y < 8) { if (v === 100) once++; else other++; }
		else if (v !== 0) other++;
	}
	check("two faces sharing an edge fill each pixel once", once === 64 && other === 0, once + " once, " + other + " wrong");
}

// Additive on black, (200, 100, 50) at alpha 0.5: A = 128, so
// (200*128 + 127) div 255 = 100, then 50 and 25; twice is (200, 100, 50);
// a third and fourth clamp red at 255.
{
	const sq = [0, 0, 4, 0, 4, 4, 0, 4];
	const one = raster([poly(sq, 200, 100, 50, 0.5, 1)], 4, 4, raster_black(4, 4));
	const twice = raster([poly(sq, 200, 100, 50, 0.5, 1), poly(sq, 200, 100, 50, 0.5, 1)], 4, 4, raster_black(4, 4));
	const four = raster([0, 1, 2, 3].map(() => poly(sq, 200, 100, 50, 0.5, 1)), 4, 4, raster_black(4, 4));
	const a = pixel(one, 4, 1, 2).join(",");
	const b = pixel(twice, 4, 3, 3).join(",");
	const c = pixel(four, 4, 0, 0).join(",");
	check("additive on black at alpha 0.5, clamped at 255", a === "100,50,25,255" && b === "200,100,50,255" && c === "255,200,100,255", a + " / " + b + " / " + c);
}

// Over at alpha 0.5: red (255, 0, 0) over an opaque blue square. A = 128:
// red (255*128 + 0*127 + 127) div 255 = 128, blue (0 + 255*127 + 127)
// div 255 = 127.
{
	const sq = [0, 0, 4, 0, 4, 4, 0, 4];
	const px = raster([poly(sq, 0, 0, 255, 1, 0), poly(sq, 255, 0, 0, 0.5, 0)], 4, 4, raster_black(4, 4));
	const v = pixel(px, 4, 2, 1).join(",");
	check("red over blue at alpha 0.5", v === "128,0,127,255", v);
}

// A polygon partly off the buffer is clipped, not wrapped to the next row.
{
	const px = raster([poly([-10, 1, 3, 1, 3, 2, -10, 2], 255, 0, 0, 1, 0)], 4, 4, raster_black(4, 4));
	const row = [0, 1, 2, 3].map((x) => pixel(px, 4, x, 1)[0]).join(",");
	let elsewhere = 0;
	for (let i = 0; i < px.length; i += 4) if (px[i] !== 0) elsewhere++;
	check("a polygon off the left edge is clipped to the buffer", row === "255,255,255,0" && elsewhere === 3, "row 1 " + row);
}

// ── Whole frames ──

const W = 320;
const H = 180;
const times = [0, 7.2 + 0.8, 33.3, 61.7];
const hashes = [];
for (const t of times) {
	const h = fnv1a(raster(frame(t, W, H), W, H, raster_black(W, H)));
	hashes.push(h);
	console.log("     t=" + t + " " + W + "x" + H + " fnv1a " + h.toString(16).padStart(8, "0"));
}
const again = times.map((t) => fnv1a(raster(frame(t, W, H), W, H, raster_black(W, H))));
check("deterministic: the same t gives the same buffer", again.every((h, i) => h === hashes[i]));
check("different t give different buffers", new Set(hashes).size === hashes.length);

// The driver's buffer, an ImageData's Uint8ClampedArray, gives the same bytes.
function clamped_black(w, h) {
	const px = new Uint8ClampedArray(w * h * 4);
	for (let i = 3; i < px.length; i += 4) px[i] = 255;
	return px;
}
{
	const typed = times.map((t) => fnv1a(raster(frame(t, W, H), W, H, clamped_black(W, H))));
	check("a Uint8ClampedArray buffer gives the same hashes", typed.every((h, i) => h === hashes[i]));
}

// Every pixel is painted by the sky: none is left at the starting black.
{
	const px = raster(frame(12.5, W, H), W, H, raster_black(W, H));
	let black = 0;
	for (let i = 0; i < px.length; i += 4) if (px[i] === 0 && px[i + 1] === 0 && px[i + 2] === 0) black++;
	check("the sky covers the whole buffer", black === 0, black + " black pixels");
}

// ── Times: the frame's polygons apart from their fill ──

function timed(w, h) {
	const polys = times.map((t) => frame(t, w, h));
	const t0 = performance.now();
	for (const t of times) frame(t, w, h);
	const t1 = performance.now();
	for (const p of polys) raster(p, w, h, raster_black(w, h));
	const t2 = performance.now();
	for (const p of polys) raster(p, w, h, clamped_black(w, h));
	const t3 = performance.now();
	const n = times.length;
	return { frame_ms: (t1 - t0) / n, plain_ms: (t2 - t1) / n, typed_ms: (t3 - t2) / n };
}
timed(W, H); // a warm-up
for (const [w, h] of [[320, 180], [1280, 720]]) {
	const r = timed(w, h);
	console.log("     " + w + "x" + h + ": frame " + r.frame_ms.toFixed(1) + " ms; raster " + r.plain_ms.toFixed(1) + " ms into a plain array, " + r.typed_ms.toFixed(1) + " ms into a Uint8ClampedArray (each with its black buffer)");
}

console.log("raster check: " + passed + " of " + total + " passed");
process.exit(passed === total ? 0 : 1);
