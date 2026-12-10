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

// The broadcast's colours (0..255).

const DEMO_WHITE = { r: 255, g: 255, b: 255 };
const DEMO_LIGHT = { r: 242, g: 244, b: 246 };
const DEMO_DARK = { r: 16, g: 22, b: 31 };
const DEMO_RED = { r: 179, g: 18, b: 27 };
const DEMO_PURPLE = { r: 97, g: 43, b: 222 };
const DEMO_GOLD = { r: 255, g: 210, b: 31 };

// The score bug's and the replay badge's cells (CSS font 15.4 px, cap 11,
// padding 6.9 px by 9.2 px, letter spacing 0.04 em).
const CELL_CAP = 11;
const CELL_SPACING = 0.055;
const CELL_HEIGHT = 29.2;
const CELL_PAD = 9.2;
// Eight directions, an eighth of a turn apart.
const DEMO_RING_X = [1, 0.7071067811865476, 0, -0.7071067811865476, -1, -0.7071067811865476, 0, 0.7071067811865476];
const DEMO_RING_Y = [0, 0.7071067811865476, 1, 0.7071067811865476, 0, -0.7071067811865476, -1, -0.7071067811865476];

function demo_style(size, slant, spacing, c, layer) {
	return { size: size, slant: slant, spacing: spacing, r: c.r, g: c.g, b: c.b, a: 1, add: 0, layer: layer, depth: 0 };
}

function demo_box(x, y, w, h, c, a, out) {
	out.push({ pts: [x, y, x + w, y, x + w, y + h, x, y + h], r: c.r, g: c.g, b: c.b, a: a, add: 0, layer: 1, depth: 0 });
}

// A cell of the bug, `back` with its text centred in `ink`, its right edge
// at `right`: as wide as the text with the padding either side, and at
// least `least`. Gives the cell's width.
function demo_cell(text, right, y, least, back, ink, out) {
	const tw = font_width(text, CELL_CAP, CELL_SPACING);
	const w = Math.max(least, tw + 2 * CELL_PAD);
	const x = right - w;
	demo_box(x, y, w, CELL_HEIGHT, back, 1, out);
	font_draw(text, x + (w - tw) / 2, y + (CELL_HEIGHT - CELL_CAP) / 2, demo_style(CELL_CAP, 0, CELL_SPACING, ink, 2), out);
	return w;
}

function cell_text_width(text) {
	return font_width(text, CELL_CAP, CELL_SPACING);
}

// The score bug, right-aligned 3.5% in and 5% down: the clock, the added
// time, the home team, the score and the away team.
function demo_bug(out) {
	const top = 27;
	let right = 926.4;
	// Its shadow first, under the five cells.
	const parts = cell_text_width("91:23") + cell_text_width("+7") + cell_text_width("ROC") + cell_text_width("2–1") + cell_text_width("CPP");
	demo_box(right - parts - 10 * CELL_PAD - 8, top + 2, parts + 10 * CELL_PAD + 8, CELL_HEIGHT, { r: 0, g: 0, b: 0 }, 0.3, out);
	right -= demo_cell("CPP", right, top, 40, DEMO_RED, DEMO_WHITE, out);
	right -= demo_cell("2–1", right, top, 40, DEMO_LIGHT, DEMO_DARK, out);
	right -= demo_cell("ROC", right, top, 40, DEMO_PURPLE, DEMO_WHITE, out);
	right -= demo_cell("+7", right, top, 0, DEMO_GOLD, DEMO_DARK, out);
	demo_cell("91:23", right, top, 55.3, DEMO_DARK, DEMO_LIGHT, out);
}

// The replay badge that takes the score's place in a replay: a red cell, a
// white dot (an octagon), REPLAY and the camera's name at three quarters the size.
function demo_badge(right, top, out) {
	const small = 8.25;
	const pad = CELL_PAD;
	const h = CELL_HEIGHT;
	const gap = 6.9;
	const dot = 9.2;
	const word = cell_text_width("REPLAY");
	const name = font_width("FAR SIDE", small, CELL_SPACING);
	const w = pad + dot + gap + word + gap + name + pad;
	const x = right - w;
	demo_box(x, top, w, h, DEMO_RED, 1, out);
	const cx = x + pad + dot / 2;
	const cy = top + h / 2;
	const disc = [];
	for (let i = 0; i < 8; i++) { disc.push(cx + dot / 2 * DEMO_RING_X[i]); disc.push(cy + dot / 2 * DEMO_RING_Y[i]); }
	out.push({ pts: disc, r: 255, g: 255, b: 255, a: 1, add: 0, layer: 2, depth: 0 });
	font_draw("REPLAY", x + pad + dot + gap, top + (h - CELL_CAP) / 2, demo_style(CELL_CAP, 0, CELL_SPACING, DEMO_WHITE, 2), out);
	const faint = demo_style(small, 0, CELL_SPACING, DEMO_WHITE, 2);
	faint.a = 0.85;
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
	demo_box(left, top, tw + 2 * pad, h, DEMO_PURPLE, 1, out);
	font_draw(title, left + pad, top + (h - size) / 2, demo_style(size, 0, spacing, DEMO_WHITE, 2), out);
	demo_box(left + tw + 2 * pad, top, lw + 2 * pad, h, DEMO_DARK, 0.92, out);
	font_draw(line, left + tw + 3 * pad, top + (h - size) / 2, demo_style(size, 0, spacing, DEMO_LIGHT, 2), out);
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
	demo_box(0, 0, 960, 540, { r: 18, g: 40, b: 26 }, 1, out);
	demo_box(0, 250, 960, 290, { r: 24, g: 52, b: 32 }, 1, out);
	const note = demo_style(12, 0, 0.06, { r: 230, g: 234, b: 238 }, 2);
	font_draw("KAVA/LIB/FONT.KAVA: A POLYGON FONT", 24, 36, note, out);
	font_draw(DEMO_GLYPHS, 24, 72, demo_style(12, 0, 0.06, DEMO_LIGHT, 2), out);
	font_draw(DEMO_GLYPHS, 24, 96, demo_style(20, 0, 0.04, DEMO_LIGHT, 2), out);
	font_draw("ABCDEFGHIJKLMNOPQRSTUVWXYZ", 24, 132, demo_style(36, 0, 0.03, DEMO_LIGHT, 2), out);
	font_draw("0123456789 :'+-–./!·", 24, 182, demo_style(36, 0, 0.03, DEMO_LIGHT, 2), out);
	demo_bug(out);
	// GOAL as the banner spells it, 3% in (CSS 80 px Impact italic, cap 60).
	const gold = demo_style(60, 0.21, 0.03, DEMO_GOLD, 3);
	const purple = demo_style(60, 0.21, 0.03, { r: 46, g: 18, b: 112 }, 3);
	demo_heavy("GOALLLLLL!", 28.8, 256, gold, purple, 1.9, 3.8, out);
	// The stinger's word (CSS 72 px, letter spacing 0.06 em), smaller here.
	const white = demo_style(44, 0.21, 0.08, DEMO_WHITE, 3);
	const red = demo_style(44, 0.21, 0.08, DEMO_RED, 3);
	font_draw("REPLAY", 30, 346 + 2.9, red, out);
	font_draw("REPLAY", 30, 346, white, out);
	demo_badge(926.4, 352, out);
	// A score at 90 pixels, right-aligned, for the largest size.
	const big = demo_style(90, 0, 0, DEMO_LIGHT, 2);
	font_draw("2–1", 926.4 - font_width("2–1", 90, 0), 236, big, out);
	demo_strap("GOAL", "ROC · NO. 9 · HEADER · 90+2'", out);
	return out;
}
