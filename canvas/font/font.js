// KavaScript's polygon font: the broadcast graphics' letters as polygons
// the scene's raster fills (canvas/campfire/raster.js, nonzero winding), so
// the text in the picture is drawn by KavaScript as everything else is, and
// comes out the same under node and compiled to wasm.
//
// kava has no modules yet: a scene's build puts this text in front of the
// scene's own (canvas/font/kava_check.shale), and strip mode writes it as
// the classic script canvas/font/font.js (canvas/font/font_js.shale), as
// kava/lib/math.kava is placed (kava/README.md, "A stopgap library").
//
// **The look.** A bold squared sans, as a stadium's scoreboard and a
// broadcast's score bug draw it: straight stems, 45° chamfers where a
// letter would round, every stroke a fifth of the cap height. The glyphs
// are drawn on a grid 20 units tall (y down, 0 the cap line and 20 the
// baseline), stems 4 units wide, most letters 14 wide, the digits 13 wide
// each so a clock's and a score's figures line up. A slant shears a glyph
// about its baseline, which gives the italic of GOAL and REPLAY.
//
// **The glyphs.** A to Z, 0 to 9, the space, and `:` `'` `+` `-` `–` `.`
// `/` `!` `·`; a to z draw as A to Z (no lowercase yet), and any other
// character draws as the hollow box of a missing glyph, so it shows.
//
// **One polygon a glyph's part.** A part is one outline with its counters
// (the holes in A, B, D, O, P, Q, R, 0, 6, 8 and 9) bridged in, so it is a
// single list of points: each hole is walked against the outline, joined to
// it by a cut along a row, there and back. The cut is horizontal, so the
// raster never sees it (a flat edge crosses no row's center) and canvas
// fills no area along it. No two polygons of a glyph overlap, so a fading
// word blends evenly. Only `:`, `!` and the box have two parts.
//
// **The API.** `font_draw(text, x, y, style, out)` pushes the text's
// polygons onto `out`, in the scene's polygon record, with (x, y) the top
// left of its first capital and `style.size` the cap height in pixels;
// `font_width(text, size, spacing)` is the width of its ink, so a caller
// right-aligns or centres it. `style.spacing` adds that fraction of the
// size between letters, and `style.slant` shifts a point right by that
// fraction of its height above the baseline (the width leaves it out).
// `font_codes_draw` and `font_codes_width` take the text as its UTF-16 code
// units, an `i32[]`, for a target that can't read a string's characters.




// The grid's cap height, and the room after each glyph, in its units.
const FONT_CAP = 20;
const FONT_GAP = 3;

// The glyphs, built at the first use from font_outlines: glyph s's code is
// FONT_CODES[s], and from FONT_AT[s] on FONT_DATA holds its advance, its
// part count and each part as a point count and its points, in grid units.
// Glyph 0 is the missing glyph's box. FONT_FAULTS gets the code of each
// glyph whose hole found no outline to its left (an outline's mistake).
const FONT_CODES = [];
const FONT_AT = [];
const FONT_DATA = [];
const FONT_FAULTS = [];

// Twice the signed area of a closed list of points: its sign says which
// way round they go.
function font_area2(pts) {
	const n = Math.trunc((pts.length) / ( 2));
	let sum = 0;
	for (let i = 0; i < n; i++) {
		const j = i + 1 === n ? 0 : i + 1;
		sum += pts[2 * i] * pts[2 * j + 1] - pts[2 * j] * pts[2 * i + 1];
	}
	return sum;
}

// Items `from` to `to` (not included) of `spec`, as their own list.
function font_points(spec, from, to) {
	const out = [];
	for (let k = from; k < to; k++) out.push(spec[k]);
	return out;
}

// The outline with `hole` bridged in: the hole's leftmost point is joined
// to the nearest edge of the outline to its left along its row, and the
// hole is walked the other way round from the outline, so nonzero winding
// leaves it empty. Gives no list when no edge is to its left.
function font_bridge(outline, hole) {
	const n = Math.trunc((outline.length) / ( 2));
	const m = Math.trunc((hole.length) / ( 2));
	const flip = font_area2(outline) > 0 === font_area2(hole) > 0;
	let lead = 0;
	for (let k = 1; k < m; k++) {
		if (hole[2 * k] < hole[2 * lead]) lead = k;
	}
	const hx = hole[2 * lead];
	const hy = hole[2 * lead + 1];
	let edge = -1;
	let cx = -Infinity;
	for (let i = 0; i < n; i++) {
		const j = i + 1 === n ? 0 : i + 1;
		const ax = outline[2 * i];
		const ay = outline[2 * i + 1];
		const bx = outline[2 * j];
		const by = outline[2 * j + 1];
		const crosses = (ay <= hy && hy < by) || (by <= hy && hy < ay);
		if (crosses) {
			const x = ax + (hy - ay) * (bx - ax) / (by - ay);
			if (x <= hx && x > cx) {
				cx = x;
				edge = i;
			}
		}
	}
	const out = [];
	if (edge < 0) return out;
	for (let i = 0; i <= edge; i++) { out.push(outline[2 * i]); out.push(outline[2 * i + 1]); }
	out.push(cx);
	out.push(hy);
	for (let s = 0; s <= m; s++) {
		const k = flip ? (lead + m - s % m) % m : (lead + s) % m;
		out.push(hole[2 * k]);
		out.push(hole[2 * k + 1]);
	}
	out.push(cx);
	out.push(hy);
	for (let i = edge + 1; i < n; i++) { out.push(outline[2 * i]); out.push(outline[2 * i + 1]); }
	return out;
}

function font_keep(part) {
	FONT_DATA.push((Math.trunc((part.length) / ( 2))));
	for (const v of part) FONT_DATA.push(v);
}

// The marks in a glyph's outlines: an outline's points follow
// FONT_OUTLINE, and a hole's, of the outline before it, FONT_HOLE (the
// grid's coordinates never reach either).
const FONT_OUTLINE = 100;
const FONT_HOLE = -100;

// One glyph from its outlines: `spec` is its width, then each outline and
// hole as its mark and its points.
function font_glyph(code, spec) {
	FONT_CODES.push(code);
	FONT_AT.push(FONT_DATA.length);
	FONT_DATA.push(spec[0] + FONT_GAP);
	let parts = 0;
	for (const v of spec) {
		if (v === FONT_OUTLINE) parts += 1;
	}
	FONT_DATA.push(parts);
	let part = [];
	let i = 1;
	while (i < spec.length) {
		let end = i + 1;
		while (end < spec.length && spec[end] !== FONT_OUTLINE && spec[end] !== FONT_HOLE) end++;
		const pts = font_points(spec, i + 1, end);
		if ((end - i - 1) % 2 !== 0 || pts.length < 6) FONT_FAULTS.push(code);
		if (spec[i] === FONT_OUTLINE) {
			if (part.length > 0) font_keep(part);
			part = pts;
		} else {
			part = font_bridge(part, pts);
			if (part.length === 0) FONT_FAULTS.push(code);
		}
		i = end;
	}
	if (part.length > 0) font_keep(part);
}

// Every glyph's outlines, on the grid (x right, y down from the cap line).
function font_outlines() {
	const O = FONT_OUTLINE;
	const H = FONT_HOLE;
	// The missing glyph: a hollow box.
	font_glyph(0, [10, O, 0, 0, 10, 0, 10, 20, 0, 20, H, 2.5, 2.5, 7.5, 2.5, 7.5, 17.5, 2.5, 17.5]);
	font_glyph(32, [4]);
	font_glyph(65, [14, O, 0, 5, 5, 0, 9, 0, 14, 5, 14, 20, 10, 20, 10, 13, 4, 13, 4, 20, 0, 20,
		H, 4, 9, 10, 9, 10, 6.7, 7.3, 4, 6.7, 4, 4, 6.7]);
	font_glyph(66, [14, O, 0, 0, 10, 0, 13, 3, 13, 7.5, 11.5, 9, 11.5, 10, 14, 12.5, 14, 15, 9, 20, 0, 20,
		H, 4, 4, 8.5, 4, 9, 4.5, 9, 7.5, 8.5, 8, 4, 8,
		H, 4, 12, 9, 12, 10, 13, 7.3, 16, 4, 16]);
	font_glyph(67, [14, O, 5, 0, 14, 0, 14, 4, 6.7, 4, 4, 6.7, 4, 13.3, 6.7, 16, 14, 16, 14, 20, 5, 20, 0, 15, 0, 5]);
	font_glyph(68, [14, O, 0, 0, 9, 0, 14, 5, 14, 15, 9, 20, 0, 20,
		H, 4, 4, 7.3, 4, 10, 6.7, 10, 13.3, 7.3, 16, 4, 16]);
	font_glyph(69, [12, O, 0, 0, 12, 0, 12, 4, 4, 4, 4, 8, 11, 8, 11, 12, 4, 12, 4, 16, 12, 16, 12, 20, 0, 20]);
	font_glyph(70, [12, O, 0, 0, 12, 0, 12, 4, 4, 4, 4, 8, 11, 8, 11, 12, 4, 12, 4, 20, 0, 20]);
	font_glyph(71, [14, O, 5, 0, 14, 0, 14, 4, 6.7, 4, 4, 6.7, 4, 13.3, 6.7, 16, 10, 16, 10, 13, 7.5, 13, 7.5, 9,
		14, 9, 14, 15, 9, 20, 5, 20, 0, 15, 0, 5]);
	font_glyph(72, [14, O, 0, 0, 4, 0, 4, 8, 10, 8, 10, 0, 14, 0, 14, 20, 10, 20, 10, 12, 4, 12, 4, 20, 0, 20]);
	font_glyph(73, [4, O, 0, 0, 4, 0, 4, 20, 0, 20]);
	font_glyph(74, [13, O, 9, 0, 13, 0, 13, 15, 8, 20, 5, 20, 0, 15, 0, 12, 4, 12, 4, 14.5, 5.5, 16, 7.5, 16, 9, 14.5]);
	font_glyph(75, [14, O, 0, 0, 4, 0, 4, 7.5, 9, 0, 13.8, 0, 7.2, 9.8, 14, 20, 9.2, 20, 4, 12.3, 4, 20, 0, 20]);
	font_glyph(76, [12, O, 0, 0, 4, 0, 4, 16, 12, 16, 12, 20, 0, 20]);
	font_glyph(77, [17, O, 0, 0, 4.5, 0, 8.5, 7, 12.5, 0, 17, 0, 17, 20, 13, 20, 13, 8, 10, 13, 7, 13, 4, 8, 4, 20, 0, 20]);
	font_glyph(78, [14, O, 0, 0, 4, 0, 10, 11, 10, 0, 14, 0, 14, 20, 10, 20, 4, 9, 4, 20, 0, 20]);
	font_glyph(79, [15, O, 5, 0, 10, 0, 15, 5, 15, 15, 10, 20, 5, 20, 0, 15, 0, 5,
		H, 6.7, 4, 8.3, 4, 11, 6.7, 11, 13.3, 8.3, 16, 6.7, 16, 4, 13.3, 4, 6.7]);
	font_glyph(80, [14, O, 0, 0, 10, 0, 14, 4, 14, 9, 11, 12, 4, 12, 4, 20, 0, 20,
		H, 4, 4, 8.5, 4, 10, 5.5, 10, 8, 4, 8]);
	font_glyph(81, [15, O, 5, 0, 10, 0, 15, 5, 15, 13, 13, 15, 15.5, 17.5, 13, 20, 11, 18, 9, 20, 5, 20, 0, 15, 0, 5,
		H, 6.7, 4, 8.3, 4, 11, 6.7, 11, 13.3, 8.3, 16, 6.7, 16, 4, 13.3, 4, 6.7]);
	font_glyph(82, [14, O, 0, 0, 10, 0, 14, 4, 14, 9, 12.5, 10.5, 14, 12, 14, 20, 10, 20, 10, 13.5, 8.5, 12, 4, 12, 4, 20, 0, 20,
		H, 4, 4, 8.5, 4, 10, 5.5, 10, 8, 4, 8]);
	font_glyph(83, [14, O, 5, 0, 14, 0, 14, 4, 5.5, 4, 4, 5.5, 4, 6.5, 5.5, 8, 9, 8, 14, 13, 14, 15, 9, 20, 0, 20,
		0, 16, 8.5, 16, 10, 14.5, 10, 13.5, 8.5, 12, 5, 12, 0, 7, 0, 5]);
	font_glyph(84, [14, O, 0, 0, 14, 0, 14, 4, 9, 4, 9, 20, 5, 20, 5, 4, 0, 4]);
	font_glyph(85, [14, O, 0, 0, 4, 0, 4, 14.5, 5.5, 16, 8.5, 16, 10, 14.5, 10, 0, 14, 0, 14, 14, 8, 20, 6, 20, 0, 14]);
	font_glyph(86, [14, O, 0, 0, 4, 0, 7, 13, 10, 0, 14, 0, 9.2, 20, 4.8, 20]);
	font_glyph(87, [20, O, 0, 0, 3.8, 0, 5.6, 12, 8.2, 0, 11.8, 0, 14.4, 12, 16.2, 0, 20, 0, 16.6, 20, 12.6, 20, 10, 9, 7.4, 20, 3.4, 20]);
	font_glyph(88, [14, O, 0, 0, 4.4, 0, 7, 5.6, 9.6, 0, 14, 0, 9.3, 10, 14, 20, 9.6, 20, 7, 14.4, 4.4, 20, 0, 20, 4.7, 10]);
	font_glyph(89, [14, O, 0, 0, 4.4, 0, 7, 6, 9.6, 0, 14, 0, 9, 11, 9, 20, 5, 20, 5, 11]);
	font_glyph(90, [13, O, 0, 0, 13, 0, 13, 4, 5, 16, 13, 16, 13, 20, 0, 20, 0, 16, 8, 4, 0, 4]);
	// The figures, each 13 wide.
	font_glyph(48, [13, O, 4.5, 0, 8.5, 0, 13, 4.5, 13, 15.5, 8.5, 20, 4.5, 20, 0, 15.5, 0, 4.5,
		H, 6.2, 4, 6.8, 4, 9, 6.2, 9, 13.8, 6.8, 16, 6.2, 16, 4, 13.8, 4, 6.2]);
	font_glyph(49, [13, O, 2.5, 3.5, 6.5, 0, 10, 0, 10, 20, 6, 20, 6, 5.5, 2.5, 7.5]);
	font_glyph(50, [13, O, 0, 0, 8.5, 0, 13, 4.5, 13, 9, 10, 12, 4, 12, 4, 16, 13, 16, 13, 20, 0, 20, 0, 11, 3, 8, 9, 8,
		9, 5.5, 7.5, 4, 0, 4]);
	font_glyph(51, [13, O, 0, 0, 8.5, 0, 13, 4.5, 13, 8.5, 11.5, 10, 13, 11.5, 13, 15.5, 8.5, 20, 0, 20, 0, 16,
		7.5, 16, 9, 14.5, 9, 13, 8, 12, 3, 12, 3, 8, 8, 8, 9, 7, 9, 5.5, 7.5, 4, 0, 4]);
	font_glyph(52, [13, O, 0, 0, 4, 0, 4, 12, 8, 12, 8, 6, 12, 6, 12, 12, 13, 12, 13, 16, 12, 16, 12, 20, 8, 20, 8, 16, 0, 16]);
	font_glyph(53, [13, O, 0, 0, 13, 0, 13, 4, 4, 4, 4, 8, 8.5, 8, 13, 12.5, 13, 15.5, 8.5, 20, 0, 20, 0, 16,
		7.5, 16, 9, 14.5, 9, 13.5, 7.5, 12, 0, 12]);
	font_glyph(54, [13, O, 4.5, 0, 13, 0, 13, 4, 6.2, 4, 4, 6.2, 4, 8, 8.5, 8, 13, 12.5, 13, 15.5, 8.5, 20, 4.5, 20, 0, 15.5, 0, 4.5,
		H, 4, 12, 7.5, 12, 9, 13.5, 9, 14.5, 7.5, 16, 5.5, 16, 4, 14.5]);
	font_glyph(55, [13, O, 0, 0, 13, 0, 13, 4.5, 7, 20, 2.7, 20, 8.6, 4, 0, 4]);
	font_glyph(56, [13, O, 4, 0, 9, 0, 12.5, 3.5, 12.5, 8.5, 11, 10, 13, 12, 13, 15.5, 8.5, 20, 4.5, 20, 0, 15.5, 0, 12, 2, 10, 0.5, 8.5, 0.5, 3.5,
		H, 4.5, 4, 8.5, 4, 8.5, 8, 4.5, 8,
		H, 4, 14.5, 4, 12, 9, 12, 9, 14.5, 7.5, 16, 5.5, 16]);
	font_glyph(57, [13, O, 8.5, 20, 0, 20, 0, 16, 6.8, 16, 9, 13.8, 9, 12, 4.5, 12, 0, 7.5, 0, 4.5, 4.5, 0, 8.5, 0, 13, 4.5, 13, 15.5,
		H, 9, 8, 5.5, 8, 4, 6.5, 4, 5.5, 5.5, 4, 7.5, 4, 9, 5.5]);
	// The punctuation the graphics print.
	font_glyph(58, [4, O, 0, 4, 4, 4, 4, 8, 0, 8, O, 0, 12, 4, 12, 4, 16, 0, 16]);
	font_glyph(39, [4, O, 0, 0, 4, 0, 3, 7, 1, 7]);
	font_glyph(43, [12, O, 4, 4, 8, 4, 8, 8, 12, 8, 12, 12, 8, 12, 8, 16, 4, 16, 4, 12, 0, 12, 0, 8, 4, 8]);
	font_glyph(45, [8, O, 0, 8, 8, 8, 8, 12, 0, 12]);
	font_glyph(8211, [11, O, 0, 8, 11, 8, 11, 12, 0, 12]);
	font_glyph(46, [4, O, 0, 16, 4, 16, 4, 20, 0, 20]);
	font_glyph(47, [9, O, 5, 0, 9, 0, 4, 20, 0, 20]);
	font_glyph(33, [4, O, 0, 0, 4, 0, 3.5, 13, 0.5, 13, O, 0, 16, 4, 16, 4, 20, 0, 20]);
	font_glyph(183, [4, O, 0, 8, 4, 8, 4, 12, 0, 12]);
}

function font_ready() {
	if (FONT_CODES.length === 0) font_outlines();
}

// The glyph for a code unit: a to z as A to Z, else the box.
function font_slot(code) {
	font_ready();
	let c = code;
	if (c >= 97 && c <= 122) c = c - 32;
	for (let s = 0; s < FONT_CODES.length; s++) {
		if (FONT_CODES[s] === c) return s;
	}
	return 0;
}

// The codes of glyphs whose holes found no outline: none when the outlines
// are right.
function font_faults() {
	font_ready();
	return FONT_FAULTS.length;
}

// The width of the text's ink in pixels, from its first glyph's left to
// its last glyph's right, at cap height `size` with `spacing` (a fraction
// of the size) between letters; a slant adds nothing.
function font_codes_width(codes, size, spacing) {
	if (codes.length === 0) return 0;
	let units = 0;
	for (const c of codes) units += FONT_DATA[FONT_AT[font_slot(c)]];
	return (units - FONT_GAP) * size / FONT_CAP + spacing * size * (codes.length - 1);
}

// The text's polygons onto `out`, its first capital's top left at (x, y).
function font_codes_draw(codes, x, y, style, out) {
	const k = style.size / FONT_CAP;
	let pen = x;
	for (const c of codes) {
		const at = FONT_AT[font_slot(c)];
		const parts = (FONT_DATA[at + 1]);
		let p = at + 2;
		for (let q = 0; q < parts; q++) {
			const n = (FONT_DATA[p]);
			const pts = [];
			for (let v = 0; v < n; v++) {
				const gx = FONT_DATA[p + 1 + 2 * v];
				const gy = FONT_DATA[p + 2 + 2 * v];
				pts.push(pen + (gx + style.slant * (FONT_CAP - gy)) * k);
				pts.push(y + gy * k);
			}
			out.push({ pts: pts, r: style.r, g: style.g, b: style.b, a: style.a, add: style.add, layer: style.layer, depth: style.depth });
			p += 1 + 2 * n;
		}
		pen += FONT_DATA[at] * k + style.spacing * style.size;
	}
}

// A string's UTF-16 code units, for the two above.
function font_codes(text) {
	const out = [];
	for (let i = 0; i < text.length; i++) out.push((text.charCodeAt(i)));
	return out;
}

function font_width(text, size, spacing) {
	return font_codes_width(font_codes(text), size, spacing);
}

function font_draw(text, x, y, style, out) {
	font_codes_draw(font_codes(text), x, y, style, out);
}
