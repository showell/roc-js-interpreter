// The reference rasterizer: the polygons of campfire.js's `frame(t, w, h)`
// filled into a pixel buffer of w * h * 4 RGBA bytes, row by row from the
// top. It is the oracle for the typed KavaScript kernel that will do the
// same in wasm, so every rule here is exact and stated:
//
// - **Subpixels.** Each vertex is rounded to 1/16 of a pixel (a 28.4 fixed
//   point, as GPUs do) and clamped to 2^20 pixels either way. From there on
//   the fill is integer arithmetic. The two steps that are not are that
//   rounding and the alpha's, `round(a * 255)`.
// - **Fill rule: nonzero winding, sampled at pixel centers, top-left.**
//   Pixel (x, y) is covered when its center (x + 1/2, y + 1/2) is inside.
//   An edge counts on a row when its top end is at or above the center's
//   height and its bottom end is below it, and a span runs from a crossing
//   at or left of a center to one strictly right of it. So a center
//   exactly on a left or top edge is in, and on a right or bottom edge out:
//   two faces that share an edge never both fill a pixel, nor both miss it.
// - **Blending, on 0..255 integers, with A = round(a * 255):**
//   over:     d = (s * A + d * (255 - A) + 127) div 255
//   additive: d = min(255, d + (s * A + 127) div 255)
//   which is canvas's `source-over` and `lighter` with globalAlpha a on an
//   opaque destination (the sky always paints one first), rounded to the
//   nearest byte. The alpha byte follows the same two rules. A polygon's
//   r, g, b and A are each clamped to 0..255 once, before its first row,
//   so the kernel proves every blended byte in range.
//
// The products in an edge's crossing reach about 2^50, past 32 bits: exact
// in a JS number (below 2^53), and an i64 in the kernel.
//
// `raster(polys, w, h, pixels)` changes nothing but `pixels` and hands it
// back. `pixels` may be a plain array or a Uint8ClampedArray (the driver
// passes an ImageData's own, so the blit needs no copy); only integers in
// 0..255 are ever stored, so the two behave alike.

var RASTER_SUB = 16;
var RASTER_HALF = 8;
var RASTER_FAR = 16777216; // 2^20 pixels, in subpixels

// a div b, rounded down, for an integer a of either sign and b > 0. A
// float quotient may be one off at these sizes, so the remainder fixes it.
function floor_div(a, b) {
	var q = Math.floor(a / b);
	var r = a - q * b;
	if (r < 0) return q - 1;
	if (r >= b) return q + 1;
	return q;
}

function ceil_div(a, b) {
	return -floor_div(-a, b);
}

// A coordinate in subpixels.
function to_sub(v) {
	var s = Math.round(v * RASTER_SUB);
	if (s > RASTER_FAR) return RASTER_FAR;
	if (s < -RASTER_FAR) return -RASTER_FAR;
	return s;
}

// The polygon's edges into `edges`, five numbers each, top end first:
// x0, y0 (the top), dx, dy (> 0), the winding (+1 down, -1 up). Flat edges
// cross no row's center and are left out. Gives the edge count.
function edge_setup(pts, edges) {
	var n = pts.length / 2;
	var count = 0;
	for (var i = 0; i < n; i++) {
		var j = i + 1 === n ? 0 : i + 1;
		var ax = to_sub(pts[2 * i]);
		var ay = to_sub(pts[2 * i + 1]);
		var bx = to_sub(pts[2 * j]);
		var by = to_sub(pts[2 * j + 1]);
		if (ay === by) continue;
		var k = 5 * count;
		if (ay < by) {
			edges[k] = ax; edges[k + 1] = ay; edges[k + 2] = bx - ax; edges[k + 3] = by - ay; edges[k + 4] = 1;
		} else {
			edges[k] = bx; edges[k + 1] = by; edges[k + 2] = ax - bx; edges[k + 3] = ay - by; edges[k + 4] = -1;
		}
		count++;
	}
	return count;
}

// The first pixel column whose center is at or right of where edge `k`
// crosses the height `yc` (subpixels): the least x with
// x * 16 + 8 >= x0 + (yc - y0) * dx / dy.
function edge_column(edges, k, yc) {
	var x0 = edges[k];
	var dx = edges[k + 2];
	var dy = edges[k + 3];
	return ceil_div((yc - edges[k + 1]) * dx + (x0 - RASTER_HALF) * dy, RASTER_SUB * dy);
}

// The row's crossings into `xs` and `ws` (column, winding), sorted by
// column with an insertion sort (a face has a handful). Gives their count.
function row_crossings(edges, count, yc, xs, ws) {
	var m = 0;
	for (var e = 0; e < count; e++) {
		var k = 5 * e;
		var top = edges[k + 1];
		if (yc < top || yc >= top + edges[k + 3]) continue;
		var x = edge_column(edges, k, yc);
		var w = edges[k + 4];
		var at = m;
		while (at > 0 && xs[at - 1] > x) {
			xs[at] = xs[at - 1];
			ws[at] = ws[at - 1];
			at--;
		}
		xs[at] = x;
		ws[at] = w;
		m++;
	}
	return m;
}

function blend_over(pixels, i, r, g, b, alpha) {
	var keep = 255 - alpha;
	pixels[i] = ((r * alpha + pixels[i] * keep + 127) / 255) | 0;
	pixels[i + 1] = ((g * alpha + pixels[i + 1] * keep + 127) / 255) | 0;
	pixels[i + 2] = ((b * alpha + pixels[i + 2] * keep + 127) / 255) | 0;
	pixels[i + 3] = ((255 * alpha + pixels[i + 3] * keep + 127) / 255) | 0;
}

function add_clamped(d, s) {
	var v = d + s;
	return v > 255 ? 255 : v;
}

// v held to 0..255: a polygon's colour and alpha pass through it once, in
// `fill_polygon`, as the kernel's do.
function byte_clamped(v) {
	if (v < 0) return 0;
	if (v > 255) return 255;
	return v;
}

function blend_add(pixels, i, r, g, b, alpha) {
	pixels[i] = add_clamped(pixels[i], ((r * alpha + 127) / 255) | 0);
	pixels[i + 1] = add_clamped(pixels[i + 1], ((g * alpha + 127) / 255) | 0);
	pixels[i + 2] = add_clamped(pixels[i + 2], ((b * alpha + 127) / 255) | 0);
	pixels[i + 3] = add_clamped(pixels[i + 3], alpha);
}

// Pixels from..to-1 of row `y`, kept inside the buffer, blended.
function span_fill(pixels, w, y, from, to, r, g, b, alpha, add) {
	var x0 = from < 0 ? 0 : from;
	var x1 = to > w ? w : to;
	// An opaque over: (s * 255 + 127) div 255 is s, whatever was there.
	if (add !== 1 && alpha === 255) {
		for (var i = 4 * (y * w + x0); i < 4 * (y * w + x1); i += 4) {
			pixels[i] = r; pixels[i + 1] = g; pixels[i + 2] = b; pixels[i + 3] = 255;
		}
		return;
	}
	for (var x = x0; x < x1; x++) {
		var i = 4 * (y * w + x);
		if (add === 1) blend_add(pixels, i, r, g, b, alpha);
		else blend_over(pixels, i, r, g, b, alpha);
	}
}

// One polygon, every row it covers, with scratch arrays the caller made.
function fill_polygon(p, w, h, pixels, edges, xs, ws) {
	var count = edge_setup(p.pts, edges);
	if (count === 0) return pixels;
	var top = edges[1];
	var bottom = edges[1] + edges[3];
	for (var e = 1; e < count; e++) {
		var et = edges[5 * e + 1];
		var eb = et + edges[5 * e + 3];
		if (et < top) top = et;
		if (eb > bottom) bottom = eb;
	}
	// Rows whose center height y * 16 + 8 is in [top, bottom).
	var y0 = ceil_div(top - RASTER_HALF, RASTER_SUB);
	var y1 = ceil_div(bottom - RASTER_HALF, RASTER_SUB);
	if (y0 < 0) y0 = 0;
	if (y1 > h) y1 = h;
	var alpha = Math.round(p.a * 255);
	if (alpha <= 0) return pixels;
	if (alpha > 255) alpha = 255;
	var r = byte_clamped(p.r);
	var g = byte_clamped(p.g);
	var b = byte_clamped(p.b);
	for (var y = y0; y < y1; y++) {
		var yc = y * RASTER_SUB + RASTER_HALF;
		var m = row_crossings(edges, count, yc, xs, ws);
		var winding = 0;
		for (var c = 0; c + 1 < m; c++) {
			winding += ws[c];
			if (winding !== 0) span_fill(pixels, w, y, xs[c], xs[c + 1], r, g, b, alpha, p.add);
		}
	}
	return pixels;
}

// Every polygon in order, painter's order being the caller's.
function raster(polys, w, h, pixels) {
	var edges = [];
	var xs = [];
	var ws = [];
	for (var i = 0; i < polys.length; i++) fill_polygon(polys[i], w, h, pixels, edges, xs, ws);
	return pixels;
}

// A buffer of w * h opaque black pixels, as a plain array.
function raster_black(w, h) {
	var pixels = new Array(w * h * 4);
	for (var i = 0; i < w * h * 4; i += 4) {
		pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0; pixels[i + 3] = 255;
	}
	return pixels;
}
