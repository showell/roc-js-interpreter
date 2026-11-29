// The font's demo, a 960 by 540 still (canvas/font/index.html): every glyph
// at 12, 20 and 36 pixels, a mock score bug (ROC 2–1 CPP, the clock and the
// added time), GOAL in the italic the broadcast uses, the replay stinger's
// word and badge, a strap, and a score at 90 pixels, all polygons of
// kava/lib/font.kava's. Its sizes, colours and places follow the corner
// kick's broadcast graphics (canvas/corner/index.html's CSS, at the
// picture's 960 by 540, a cap height about 0.71 of the CSS font's size).
//
// kava/lib/font.kava's text goes in front of this one, as modules would
// import it; canvas/font/font_js.shale strips the two into font.js and
// demo.js for the page.

const DEMO_GLYPHS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ 0123456789 :'+-–./!·";
// Eight directions, an eighth of a turn apart.
const DEMO_RING_X = [1, 0.7071067811865476, 0, -0.7071067811865476, -1, -0.7071067811865476, 0, 0.7071067811865476];
const DEMO_RING_Y = [0, 0.7071067811865476, 1, 0.7071067811865476, 0, -0.7071067811865476, -1, -0.7071067811865476];

function demo_style(size, slant, spacing, r, g, b, layer) {
	return { size: size, slant: slant, spacing: spacing, r: r, g: g, b: b, a: 1, add: 0, layer: layer, depth: 0 };
}

function demo_box(x, y, w, h, r, g, b, a, out) {
	out.push({ pts: [x, y, x + w, y, x + w, y + h, x, y + h], r: r, g: g, b: b, a: a, add: 0, layer: 1, depth: 0 });
}

// A box of colour with its text centred: `w` at least `least`, the text's
// width with `pad` either side. Gives the box's width.
function demo_cell(text, right, y, h, least, pad, back, ink, out) {
	const tw = font_width(text, ink.size, ink.spacing);
	const w = Math.max(least, tw + 2 * pad);
	const x = right - w;
	demo_box(x, y, w, h, back.r, back.g, back.b, 1, out);
	font_draw(text, x + (w - tw) / 2, y + (h - ink.size) / 2, ink, out);
	return w;
}

// The score bug, right-aligned 3.5% in and 5% down: the clock, the added
// time, the home team, the score and the away team (CSS font 15.4 px, cap
// 11, padding 6.9 px by 9.2 px, letter spacing 0.04 em).
function demo_bug(out) {
	const size = 11;
	const spacing = 0.055;
	const h = 29.2;
	const pad = 9.2;
	const top = 27;
	const light = demo_style(size, 0, spacing, 242, 244, 246, 2);
	const white = demo_style(size, 0, spacing, 255, 255, 255, 2);
	const dark = demo_style(size, 0, spacing, 16, 22, 31, 2);
	let right = 926.4;
	// Its shadow first, under the five cells.
	const parts = font_width("91:23", size, spacing) + font_width("+7", size, spacing) + font_width("ROC", size, spacing) + font_width("2–1", size, spacing) + font_width("CPP", size, spacing);
	demo_box(right - parts - 10 * pad - 8, top + 2, parts + 10 * pad + 8, h, 0, 0, 0, 0.3, out);
	right -= demo_cell("CPP", right, top, h, 40, pad, demo_style(size, 0, 0, 179, 18, 27, 1), white, out);
	right -= demo_cell("2–1", right, top, h, 40, pad, demo_style(size, 0, 0, 242, 244, 246, 1), dark, out);
	right -= demo_cell("ROC", right, top, h, 40, pad, demo_style(size, 0, 0, 97, 43, 222, 1), white, out);
	right -= demo_cell("+7", right, top, h, 0, pad, demo_style(size, 0, 0, 255, 210, 31, 1), dark, out);
	demo_cell("91:23", right, top, h, 55.3, pad, demo_style(size, 0, 0, 16, 22, 31, 1), light, out);
}

// The replay badge that takes the score's place in a replay: a red cell, a
// white dot (an octagon), REPLAY and the camera's name at three quarters the size.
function demo_badge(right, top, out) {
	const size = 11;
	const small = 8.25;
	const h = 29.2;
	const pad = 9.2;
	const gap = 6.9;
	const dot = 9.2;
	const word = font_width("REPLAY", size, 0.055);
	const name = font_width("FAR SIDE", small, 0.055);
	const w = pad + dot + gap + word + gap + name + pad;
	const x = right - w;
	demo_box(x, top, w, h, 179, 18, 27, 1, out);
	const cx = x + pad + dot / 2;
	const cy = top + h / 2;
	const disc = [];
	for (let i = 0; i < 8; i++) disc.push(cx + dot / 2 * DEMO_RING_X[i], cy + dot / 2 * DEMO_RING_Y[i]);
	out.push({ pts: disc, r: 255, g: 255, b: 255, a: 1, add: 0, layer: 2, depth: 0 });
	font_draw("REPLAY", x + pad + dot + gap, top + (h - size) / 2, demo_style(size, 0, 0.055, 255, 255, 255, 2), out);
	const faint = { size: small, slant: 0, spacing: 0.055, r: 255, g: 255, b: 255, a: 0.85, add: 0, layer: 2, depth: 0 };
	font_draw("FAR SIDE", x + pad + dot + gap + word + gap, top + (h - small) / 2, faint, out);
}

// The strap, 5% in and 11% up: its title on purple, its line on the dark
// (CSS font 22 px, cap 15.7, padding 9.9 px by 15.5 px, spacing 0.05 em).
function demo_strap(title, line, out) {
	const size = 15.7;
	const spacing = 0.07;
	const h = 41.8;
	const pad = 15.5;
	const top = 480.6 - h;
	const left = 48;
	const tw = font_width(title, size, spacing);
	const lw = font_width(line, size, spacing);
	demo_box(left, top, tw + 2 * pad, h, 97, 43, 222, 1, out);
	font_draw(title, left + pad, top + (h - size) / 2, demo_style(size, 0, spacing, 255, 255, 255, 2), out);
	demo_box(left + tw + 2 * pad, top, lw + 2 * pad, h, 16, 22, 31, 0.92, out);
	font_draw(line, left + tw + 3 * pad, top + (h - size) / 2, demo_style(size, 0, spacing, 242, 244, 246, 2), out);
}

// A word in the broadcast's italic heavy with its outline and its drop
// shadow, both in `edge`: the outline is the word again nudged eight ways
// by `stroke`, under the word itself.
function demo_heavy(text, x, y, fill, edge, stroke, drop, out) {
	font_draw(text, x, y + drop, edge, out);
	for (let i = 0; i < 8; i++) font_draw(text, x + stroke * DEMO_RING_X[i], y + stroke * DEMO_RING_Y[i], edge, out);
	font_draw(text, x, y, fill, out);
}

function font_demo() {
	const out = [];
	demo_box(0, 0, 960, 540, 18, 40, 26, 1, out);
	demo_box(0, 250, 960, 290, 24, 52, 32, 1, out);
	const note = demo_style(12, 0, 0.06, 230, 234, 238, 2);
	font_draw("KAVA/LIB/FONT.KAVA: A POLYGON FONT", 24, 36, note, out);
	font_draw(DEMO_GLYPHS, 24, 72, demo_style(12, 0, 0.06, 242, 244, 246, 2), out);
	font_draw(DEMO_GLYPHS, 24, 96, demo_style(20, 0, 0.04, 242, 244, 246, 2), out);
	font_draw("ABCDEFGHIJKLMNOPQRSTUVWXYZ", 24, 132, demo_style(36, 0, 0.03, 242, 244, 246, 2), out);
	font_draw("0123456789 :'+-–./!·", 24, 182, demo_style(36, 0, 0.03, 242, 244, 246, 2), out);
	demo_bug(out);
	// GOAL as the banner spells it, 3% in (CSS 80 px Impact italic, cap 60).
	const gold = demo_style(60, 0.21, 0.03, 255, 210, 31, 3);
	const purple = demo_style(60, 0.21, 0.03, 46, 18, 112, 3);
	demo_heavy("GOALLLLLL!", 28.8, 256, gold, purple, 1.9, 3.8, out);
	// The stinger's word (CSS 72 px, letter spacing 0.06 em), smaller here.
	const white = demo_style(44, 0.21, 0.08, 255, 255, 255, 3);
	const red = demo_style(44, 0.21, 0.08, 179, 18, 27, 3);
	font_draw("REPLAY", 30, 346 + 2.9, red, out);
	font_draw("REPLAY", 30, 346, white, out);
	demo_badge(926.4, 352, out);
	// A score at 90 pixels, right-aligned, for the largest size.
	const big = demo_style(90, 0, 0, 242, 244, 246, 2);
	font_draw("2–1", 926.4 - font_width("2–1", 90, 0), 236, big, out);
	demo_strap("GOAL", "ROC · NO. 9 · HEADER · 90+2'", out);
	return out;
}
