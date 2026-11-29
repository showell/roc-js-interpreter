// Eight Queens, solved by backtracking: a pure core, no DOM, no Math.random,
// no Map. `frame(t, width, height)` gives the polygons to paint at `t`
// seconds, in screen space and painter's order, each { pts, r, g, b, a, add,
// layer, depth } as the campfire and the corner kick give them. `hud(t)`
// gives the counters, the caption and the strap, and `strip(t)` the row of
// positions across the top, for the page to print.
//
// The whole search is worked out once, before the first frame, as a list of
// events (place, stuck, advance, remove, solution), each given a start and a
// length; a frame finds its event by t and draws the board part way through
// it. Rows are numbered from the bottom, 0 to 7, and a row's queen sits in a
// column 0 to 7, shown as 1 to 8 in the strip and a to h on the board's edge.
//
// ═══ THE STORY: edit this part ═══
//
// Why a function: the story is read by code further down, and a top-level
// `const` holding it would have to come after everything it names. A function
// declaration is hoisted, so `story()` can sit here at the top.
function story() {
	return {
		n: 8, // the board's size and the number of queens
		// Each event's length in seconds at the opening pace, speed 1.
		beat: { intro: 3.0, place: 1.1, advance: 1.5, remove: 1.3, stuck: 1.7, solution: 3.6, final: 7.0 },
		// The shortest each beat may get, however fast the search runs: the
		// stuck beat stays a visible red flash, and a solution stays long
		// enough to see the queens glow and the family ghost land.
		floor: { place: 0.0, advance: 0.0, remove: 0.0, stuck: 0.15, solution: 0.75 },
		// The pace, in five stretches. Each ramp is an S-curve on the
		// logarithm of the speed, over seconds of the page's clock.
		//   1. Speed 1 through the first stuck beat in the top row.
		//   2. A ramp over `warm_seconds` up to `warm_to`, held until the
		//      first solution, which must come by `first_by` seconds.
		//   3. The first solution: a victory lap of `victory` seconds.
		//   4. Speed 1 again until the search is plainly under way: the top
		//      queen comes off and the first advance after it lands.
		//   5. A ramp over `run_seconds` up to `cap`. From `snap_from` on, the
		//      moves snap (no lifts, slides or fades), the stuck beats are
		//      dropped, and a solution is a green flash of `flash` seconds.
		pace: { warm_seconds: 8, warm_to: 25, first_by: 45, victory: 6.5, run_seconds: 24, cap: 60, snap_from: 16, flash: 0.4 },
		// A solution's beat, before the snap, goes by its number, not the
		// speed: the second gets `beat.solution`, each after it
		// `solution_decay` of the one before, down to its floor.
		solution_decay: 0.88,
		// In the stuck beat the queen that locked the board trembles: `shake`
		// of a square, `shakes` times a second at the opening pace.
		stuck: { shake: 0.05, shakes: 7 },
		// A queen lifts `lift` of a square off the board to move.
		lift: 0.32,
		// The commentary runs while the speed is under `caption_until`, and
		// fades out over the doubling after it.
		caption_until: 3,
		// The colours, 0 to 255: the board's two squares, the queens (the Roc
		// logo's purple), their outline, the glow at a solution, the stuck
		// row's red and the attacked squares' shade.
		colours: {
			light: [238, 220, 186], dark: [176, 132, 96], frame: [74, 52, 38],
			queen: [97, 43, 222], rim: [34, 14, 82], shine: [196, 172, 255],
			glow: [255, 206, 64], stuck: [214, 40, 40], shade: [40, 24, 16], safe: [60, 170, 90],
			ghost: [255, 226, 120], bg: [18, 22, 28], win: [70, 220, 110],
		},
	};
}

// ═══ The search ═══

// Whether a queen at (row, col) is safe from the queens in rows below it.
function is_safe(cols, row, col) {
	for (let below = 0; below < row; below++) {
		const other = cols[below];
		if (other === col || Math.abs(other - col) === row - below) return false;
	}
	return true;
}

// The first safe column in `row` at or after `from`, or -1.
function first_safe(cols, row, from, n) {
	for (let col = from; col < n; col++) {
		if (is_safe(cols, row, col)) return col;
	}
	return -1;
}

// The real backtracking search, as the list of what happens on the board.
// Each event is { kind, row, from, to, before, after }: `before` and `after`
// the columns of the queens on the board, bottom row first.
//   place: a new queen takes the first safe square of `row`, column `to`.
//   stuck: `row` has no safe square left; the board is locked.
//   advance: the queen of `row` moves from `from` to its next safe square, `to`.
//   remove: the queen of `row` has no next safe square and comes off, from `from`.
//   solution: eight queens, none attacking.
// The search stops at the last solution, `limit` of them.
function search(n, limit) {
	const events = [];
	const board = [];
	let found = 0;
	function note(kind, row, from, to, before) {
		events.push({ kind: kind, row: row, from: from, to: to, before: before, after: board.slice() });
	}
	let start = board.slice();
	board.push(0);
	note("place", 0, -1, 0, start);
	let going = true;
	while (going) {
		const height = board.length;
		if (height === n) {
			found++;
			note("solution", n - 1, -1, -1, board.slice());
			if (found === limit) break;
		} else {
			const col = first_safe(board, height, 0, n);
			if (col >= 0) {
				start = board.slice();
				board.push(col);
				note("place", height, -1, col, start);
				continue;
			}
			note("stuck", height, -1, -1, board.slice());
		}
		// Back up: the top queen moves to its next safe square, or comes off
		// and the one below it tries, and so on.
		let moved = false;
		while (!moved && board.length > 0) {
			const top = board.length - 1;
			const was = board[top];
			const next = first_safe(board, top, was + 1, n);
			start = board.slice();
			if (next >= 0) {
				board[top] = next;
				note("advance", top, was, next, start);
				moved = true;
			} else {
				board.pop();
				note("remove", top, was, -1, start);
			}
		}
		if (!moved) going = false;
	}
	return events;
}

// ═══ Symmetry: the families of solutions ═══

// The eight ways to turn or mirror the board, each mapping (x, y), the
// column and the row, to another square.
const TURNS = [
	{ name: "the same", rot: 0, axis: -1 },
	{ name: "a quarter turn of", rot: 1, axis: -1 },
	{ name: "a half turn of", rot: 2, axis: -1 },
	{ name: "three quarter turns of", rot: 3, axis: -1 },
	{ name: "the mirror of", rot: 0, axis: 0 }, // left to right
	{ name: "the upside-down of", rot: 0, axis: 1 }, // top to bottom
	{ name: "the diagonal mirror of", rot: 0, axis: 2 }, // across a1-h8
	{ name: "the other diagonal mirror of", rot: 0, axis: 3 }, // across a8-h1
];

// The square (x, y) under turn `k`, on a board of `n`.
function turn_square(k, x, y, n) {
	const m = n - 1;
	const tr = TURNS[k];
	if (tr.axis === 0) return [m - x, y];
	if (tr.axis === 1) return [x, m - y];
	if (tr.axis === 2) return [y, x];
	if (tr.axis === 3) return [m - y, m - x];
	if (tr.rot === 1) return [y, m - x];
	if (tr.rot === 2) return [m - x, m - y];
	if (tr.rot === 3) return [m - y, x];
	return [x, y];
}

// A solution's columns under turn `k`, row by row.
function turn_solution(k, cols, n) {
	const out = [];
	for (let i = 0; i < n; i++) out.push(-1);
	for (let row = 0; row < n; row++) {
		const sq = turn_square(k, cols[row], row, n);
		out[sq[1]] = sq[0];
	}
	return out;
}

function same_cols(a, b) {
	for (let i = 0; i < a.length; i++) {
		if (a[i] !== b[i]) return false;
	}
	return true;
}

// For each solution in order: its family (counted from 1 as families are
// first met), and, when an earlier solution is in its family, the first such
// one and the turn that takes it there.
function families(solutions, n) {
	const out = [];
	let count = 0;
	for (let i = 0; i < solutions.length; i++) {
		let found = null;
		for (let j = 0; j < i && found === null; j++) {
			if (out[j].earlier >= 0) continue;
			for (let k = 1; k < 8 && found === null; k++) {
				if (same_cols(turn_solution(k, solutions[j], n), solutions[i])) found = { earlier: j, turn: k };
			}
		}
		if (found === null) {
			count++;
			out.push({ family: count, earlier: -1, turn: 0 });
		} else {
			out.push({ family: out[found.earlier].family, earlier: found.earlier, turn: found.turn });
		}
	}
	return out;
}

// ═══ The plan: the events, timed ═══

function smooth(x) {
	const c = Math.min(1, Math.max(0, x));
	return c * c * (3 - 2 * c);
}

let PLAN = null;

// The whole loop, worked out once: the intro, the search's events each with
// its start, length and speed, the counters after each, and the final beat.
function plan() {
	if (PLAN !== null) return PLAN;
	const S = story();
	const found = search(S.n, 92);
	const solutions = [];
	for (const e of found) {
		if (e.kind === "solution") solutions.push(e.after);
	}
	const fam = families(solutions, S.n);
	// The stretches' edges: the first stuck beat in the top row, the first
	// solution, and the first advance after it.
	let top_stuck = -1;
	let first_win = -1;
	let resumed = -1;
	for (let i = 0; i < found.length; i++) {
		const k = found[i].kind;
		if (top_stuck < 0 && k === "stuck" && found[i].row === S.n - 1) top_stuck = i;
		if (first_win < 0 && k === "solution") first_win = i;
		if (first_win >= 0 && resumed < 0 && k === "advance") resumed = i;
	}
	const pace = S.pace;
	// When each ramp starts, on the page's clock: set as the loop below
	// reaches the event after its stretch's edge.
	let warm_from = 0;
	let run_from = 0;
	// The speed of event i, starting at `now`, stretch by stretch.
	function speed_of(i, now) {
		if (i <= top_stuck) return 1;
		if (i < first_win) return math_pow(pace.warm_to, smooth((now - warm_from) / pace.warm_seconds));
		if (i <= resumed) return 1;
		return math_pow(pace.cap, smooth((now - run_from) / pace.run_seconds));
	}
	const events = [];
	let clock = 0;
	events.push({ kind: "intro", row: -1, from: -1, to: -1, before: [], after: [], start: 0, dur: S.beat.intro, speed: 1, snap: false, victory: false, solutions: 0, backtracks: 0, dead_ends: 0 });
	clock = S.beat.intro;
	let solved = 0;
	let backs = 0;
	let dead = 0;
	for (let i = 0; i < found.length; i++) {
		const e = found[i];
		if (i === top_stuck + 1) warm_from = clock;
		if (i === resumed + 1) run_from = clock;
		const speed = speed_of(i, clock);
		const snap = i > resumed && speed >= pace.snap_from;
		if (e.kind === "solution") solved++;
		if (e.kind === "advance" || e.kind === "remove") backs++;
		if (e.kind === "stuck") dead++;
		// In the snap the stuck beats are dropped: the board doesn't change
		// in one, so the next move follows straight on.
		if (snap && e.kind === "stuck") continue;
		let dur = Math.max(S.beat[e.kind] / speed, S.floor[e.kind]);
		if (e.kind === "solution") {
			if (i === first_win) dur = pace.victory;
			else if (snap) dur = pace.flash;
			else dur = Math.max(S.floor.solution, S.beat.solution * math_pow(S.solution_decay, solved - 2));
		}
		const timed = { kind: e.kind, row: e.row, from: e.from, to: e.to, before: e.before, after: e.after, start: clock, dur: dur, speed: speed, snap: snap, victory: i === first_win, solutions: solved, backtracks: backs, dead_ends: dead };
		if (e.kind === "solution") {
			const f = fam[solved - 1];
			timed.number = solved;
			timed.family = f.family;
			timed.earlier = f.earlier;
			timed.turn = f.turn;
			timed.earlier_cols = f.earlier >= 0 ? solutions[f.earlier] : null;
		}
		events.push(timed);
		clock += dur;
	}
	const last = events[events.length - 1];
	let family_count = 0;
	for (const f of fam) family_count = Math.max(family_count, f.family);
	events.push({ kind: "final", row: -1, from: -1, to: -1, before: last.after, after: [], start: clock, dur: S.beat.final, speed: last.speed, snap: false, victory: false, solutions: solved, backtracks: backs, dead_ends: dead });
	clock += S.beat.final;
	PLAN = { story: S, events: events, cycle: clock, solutions: solutions, families: fam, family_count: family_count };
	return PLAN;
}

// The event under t (looped), and how far through it t is, 0 to 1.
function event_at(t) {
	const P = plan();
	const cycle = P.cycle;
	const looped = t - Math.floor(t / cycle) * cycle;
	let lo = 0;
	let hi = P.events.length - 1;
	while (lo < hi) {
		const mid = Math.floor((lo + hi + 1) / 2);
		if (P.events[mid].start <= looped) lo = mid;
		else hi = mid - 1;
	}
	const e = P.events[lo];
	return { index: lo, event: e, u: Math.min(1, Math.max(0, (looped - e.start) / e.dur)), local: looped - e.start, looped: looped };
}

// ═══ The board at t: where each queen is ═══

function ease(x) {
	const c = Math.min(1, Math.max(0, x));
	return 0.5 - 0.5 * math_cos(Math.PI * c);
}

// The queens as they stand at t: each { row, x (a column, maybe between two
// while sliding), lift (squares off the board), alpha, scale, moving }.
// `columns` is what the strip reads: each row's column, or -1 for none, as
// the board shows it at t (a sliding queen counts once it lands).
function board_at(t) {
	const at = event_at(t);
	const e = at.event;
	const u = at.u;
	const S = plan().story;
	const queens = [];
	const columns = [];
	for (let r = 0; r < S.n; r++) columns.push(-1);
	if (e.snap) {
		// In the snap a move is made the instant its event starts: the
		// board is the event's `after` throughout.
		for (let r = 0; r < e.after.length; r++) {
			queens.push({ row: r, x: e.after[r], lift: 0, alpha: 1, scale: 1, moving: false });
			columns[r] = e.after[r];
		}
		return { at: at, queens: queens, columns: columns };
	}
	const before = e.before;
	for (let r = 0; r < before.length; r++) {
		if ((e.kind === "advance" || e.kind === "remove") && r === e.row) continue;
		queens.push({ row: r, x: before[r], lift: 0, alpha: 1, scale: 1, moving: false });
		columns[r] = before[r];
	}
	if (e.kind === "place") {
		// The new queen drops onto its square from above and settles.
		const fall = ease(u / 0.7);
		queens.push({ row: e.row, x: e.to, lift: S.lift * 2.2 * (1 - fall), alpha: Math.min(1, u / 0.35), scale: 1, moving: u < 0.7 });
		if (u >= 0.7) columns[e.row] = e.to;
	} else if (e.kind === "advance") {
		// It lifts, slides along its row past the squares under attack, and
		// sets down on its next safe one.
		const up = ease(u / 0.22);
		const down = ease((u - 0.78) / 0.22);
		const slide = ease((u - 0.22) / 0.56);
		queens.push({ row: e.row, x: e.from + (e.to - e.from) * slide, lift: S.lift * (up - down), alpha: 1, scale: 1, moving: u < 1 });
		// The strip's digit changes in place as the queen sets down.
		columns[e.row] = u >= 0.78 ? e.to : e.from;
	} else if (e.kind === "remove") {
		// It lifts, rises and fades away.
		const up = ease(u);
		queens.push({ row: e.row, x: e.from, lift: S.lift + 1.1 * up, alpha: 1 - ease((u - 0.25) / 0.75), scale: 1 - 0.25 * up, moving: true });
		// The strip's cell empties as the queen is half gone.
		columns[e.row] = u < 0.5 ? e.from : -1;
	} else if (e.kind === "final") {
		// The 92nd solution holds, then every queen lifts off together.
		const off = ease((u - 0.78) / 0.22);
		for (const q of queens) {
			q.lift = (S.lift + 1.2) * off;
			q.alpha = 1 - off;
			q.moving = off > 0;
		}
		if (off > 0) for (let r = 0; r < S.n; r++) columns[r] = -1;
	}
	return { at: at, queens: queens, columns: columns };
}

// ═══ Drawing ═══

const LAYER_BG = 0;
const LAYER_BOARD = 1;
const LAYER_MARKS = 2;
const LAYER_RAYS = 3;
const LAYER_QUEENS = 4;
const LAYER_GLOW = 5;
const LAYER_LIFTED = 6;
const LAYER_GHOST = 7;
const LAYER_FLASH = 8;

function clamp255(v) {
	return Math.round(Math.min(255, Math.max(0, v)));
}

// One polygon, its colour [r, g, b] and alpha.
function emit(out, pts, colour, alpha, layer, add) {
	out.push({ pts: pts, r: clamp255(colour[0]), g: clamp255(colour[1]), b: clamp255(colour[2]), a: Math.min(1, Math.max(0, alpha)), add: add, layer: layer, depth: 0 });
}

function rect(out, x0, y0, x1, y1, colour, alpha, layer) {
	emit(out, [x0, y0, x1, y0, x1, y1, x0, y1], colour, alpha, layer, 0);
}

// A line from (ax, ay) to (bx, by), `width` wide, as a quad.
function line(out, ax, ay, bx, by, width, colour, alpha, layer) {
	const dx = bx - ax;
	const dy = by - ay;
	const len = Math.sqrt(dx * dx + dy * dy);
	if (len < 1e-6) return;
	const nx = -dy / len * width / 2;
	const ny = dx / len * width / 2;
	emit(out, [ax + nx, ay + ny, bx + nx, by + ny, bx - nx, by - ny, ax - nx, ay - ny], colour, alpha, layer, 0);
}

// A regular polygon of `sides` around (cx, cy), radii rx and ry.
function blob(out, cx, cy, rx, ry, sides, colour, alpha, layer, add) {
	const pts = [];
	for (let k = 0; k < sides; k++) {
		const ang = 2 * Math.PI * k / sides;
		pts.push(cx + rx * math_cos(ang), cy + ry * math_sin(ang));
	}
	emit(out, pts, colour, alpha, layer, add);
}

// A cross over a square, two strokes.
function cross(out, x, y, size, width, colour, alpha, layer) {
	const m = size * 0.28;
	line(out, x + m, y + m, x + size - m, y + size - m, width, colour, alpha, layer);
	line(out, x + size - m, y + m, x + m, y + size - m, width, colour, alpha, layer);
}

// The queen's silhouette, in a unit square (y down): a five-pointed crown
// on a band and a base.
const CROWN = [0.28, 0.64, 0.13, 0.3, 0.27, 0.47, 0.34, 0.23, 0.43, 0.45, 0.5, 0.16, 0.57, 0.45, 0.66, 0.23, 0.73, 0.47, 0.87, 0.3, 0.72, 0.64];
const BAND = [0.26, 0.64, 0.74, 0.64, 0.76, 0.72, 0.24, 0.72];
const BASE = [0.18, 0.74, 0.82, 0.74, 0.84, 0.86, 0.16, 0.86];
const TIPS = [0.13, 0.3, 0.34, 0.23, 0.5, 0.16, 0.66, 0.23, 0.87, 0.3];

// The shape's points placed in a square at (x, y) of side `size`, scaled
// `k` about the square's middle.
function placed(shape, x, y, size, k) {
	const pts = [];
	for (let i = 0; i < shape.length; i += 2) {
		pts.push(x + size * (0.5 + (shape[i] - 0.5) * k), y + size * (0.5 + (shape[i + 1] - 0.5) * k));
	}
	return pts;
}

// One queen in the square at (x, y): an outline, the body and a shine.
function queen(out, x, y, size, k, alpha, layer, C) {
	for (const shape of [CROWN, BAND, BASE]) emit(out, placed(shape, x, y, size, k * 1.1), C.rim, alpha, layer, 0);
	for (let i = 0; i < TIPS.length; i += 2) {
		blob(out, x + size * (0.5 + (TIPS[i] - 0.5) * k * 1.1), y + size * (0.5 + (TIPS[i + 1] - 0.5) * k * 1.1), size * 0.065 * k, size * 0.065 * k, 8, C.rim, alpha, layer, 0);
	}
	for (const shape of [CROWN, BAND, BASE]) emit(out, placed(shape, x, y, size, k), C.queen, alpha, layer, 0);
	for (let i = 0; i < TIPS.length; i += 2) {
		blob(out, x + size * (0.5 + (TIPS[i] - 0.5) * k), y + size * (0.5 + (TIPS[i + 1] - 0.5) * k), size * 0.05 * k, size * 0.05 * k, 8, C.queen, alpha, layer, 0);
	}
	emit(out, placed([0.3, 0.66, 0.7, 0.66, 0.7, 0.69, 0.3, 0.69], x, y, size, k), C.shine, alpha * 0.8, layer, 0);
}

// Where the board sits on the screen (its left, its top, its side and a
// square's), and the panel that holds the list of solutions. On a wide
// screen the panel stands to the board's right, the board moving left to
// make room when it must; on a tall one (a phone) it sits under the board.
function layout(width, height, n) {
	const gap = height * 0.03;
	if (width >= height * 1.15) {
		const panel_w = Math.min(height * 0.42, width * 0.3);
		const side = Math.min(height * 0.74, width - panel_w - 3 * gap);
		const top = height * 0.56 - side / 2;
		let left = (width - side) / 2;
		if (left < panel_w + 2 * gap) left = (width - side - panel_w - gap) / 2;
		const px = left + side + gap;
		return { left: left, top: top, sq: side / n, side: side, panel: { x: px, y: top, w: Math.min(panel_w, width - px - gap / 2), h: side } };
	}
	const side = Math.min(width * 0.92, height * 0.52);
	const top = height * 0.17;
	const left = (width - side) / 2;
	const py = top + side + gap * 1.2;
	return { left: left, top: top, sq: side / n, side: side, panel: { x: left, y: py, w: side, h: height * 0.9 - py } };
}

// The squares in `row` attacked by queens below it (each the nearest
// attacker's row, or -1 for a safe square).
function attackers(cols, row, n) {
	const out = [];
	for (let col = 0; col < n; col++) {
		let by = -1;
		for (let r = 0; r < Math.min(row, cols.length); r++) {
			if (cols[r] === col || Math.abs(cols[r] - col) === row - r) by = r;
		}
		out.push(by);
	}
	return out;
}

function frame(t, width, height) {
	const P = plan();
	const S = P.story;
	const C = S.colours;
	const n = S.n;
	const out = [];
	const L = layout(width, height, n);
	const B = board_at(t);
	const e = B.at.event;
	const u = B.at.u;
	const sq = L.sq;
	// Screen x of a column, screen y of a row (the bottom row is row 0).
	const sx = (col) => L.left + col * sq;
	const sy = (row) => L.top + (n - 1 - row) * sq;

	rect(out, 0, 0, width, height, C.bg, 1, LAYER_BG);
	const rim = sq * 0.18;
	rect(out, L.left - rim, L.top - rim, L.left + L.side + rim, L.top + L.side + rim, C.frame, 1, LAYER_BOARD);
	for (let r = 0; r < n; r++) {
		for (let c = 0; c < n; c++) {
			rect(out, sx(c), sy(r), sx(c) + sq, sy(r) + sq, (r + c) % 2 === 0 ? C.dark : C.light, 1, LAYER_BOARD);
		}
	}

	// The queens settled on the board, for the shading.
	const settled = [];
	for (const q of B.queens) {
		if (!q.moving) settled.push(q);
	}
	const cols_settled = [];
	for (let r = 0; r < n; r++) cols_settled.push(-1);
	for (const q of settled) cols_settled[q.row] = q.x;

	// The row the search is deciding: the new queen's, the moving one's, or
	// the dead row. Its attacked squares are crossed; the rows above it are
	// shaded where they are already attacked.
	let focus = -1;
	if (e.kind === "place" || e.kind === "advance" || e.kind === "stuck") focus = e.row;
	const below_focus = focus >= 0 ? e.before.slice(0, focus) : [];
	const settled_list = [];
	for (let r = 0; r < n && cols_settled[r] >= 0; r++) settled_list.push(cols_settled[r]);
	// In the snap the marks would only flicker, so there are none.
	if (e.snap) focus = -1;
	for (let r = settled_list.length; r < n && !e.snap; r++) {
		if (r === focus) continue;
		const hit = attackers(settled_list, r, n);
		for (let c = 0; c < n; c++) {
			if (hit[c] >= 0) rect(out, sx(c), sy(r), sx(c) + sq, sy(r) + sq, C.shade, 0.28, LAYER_MARKS);
		}
	}
	if (focus >= 0) {
		const hit = attackers(below_focus, focus, n);
		const stuck = e.kind === "stuck";
		// The stuck row flashes red, every square crossed.
		const pulse = stuck ? 0.55 + 0.45 * math_cos(2 * Math.PI * Math.min(3, 1 + Math.floor(e.dur * 1.6)) * u) : 0;
		for (let c = 0; c < n; c++) {
			const x = sx(c);
			const y = sy(focus);
			if (stuck) {
				rect(out, x, y, x + sq, y + sq, C.stuck, 0.35 + 0.35 * pulse, LAYER_MARKS);
				cross(out, x, y, sq, sq * 0.09, [255, 240, 240], 0.9, LAYER_MARKS);
			} else if (hit[c] >= 0) {
				rect(out, x, y, x + sq, y + sq, C.shade, 0.38, LAYER_MARKS);
				cross(out, x, y, sq, sq * 0.07, C.stuck, 0.85, LAYER_MARKS);
			} else {
				blob(out, x + sq / 2, y + sq / 2, sq * 0.09, sq * 0.09, 10, C.safe, 0.8, LAYER_MARKS, 0);
			}
		}
		// In the stuck beat, a ray from each square's attacker shows why.
		if (stuck) {
			for (let c = 0; c < n; c++) {
				if (hit[c] < 0) continue;
				const from_x = sx(below_focus[hit[c]]) + sq / 2;
				const from_y = sy(hit[c]) + sq / 2;
				line(out, from_x, from_y, sx(c) + sq / 2, sy(focus) + sq / 2, sq * 0.035, C.stuck, 0.7 * Math.min(1, u * 6), LAYER_RAYS);
			}
		}
	}

	// A solution, and the final beat: the queens glow, pulsing.
	const glowing = e.kind === "solution" || (e.kind === "final" && u < 0.8);
	const glow = glowing ? 0.55 + 0.45 * math_sin(Math.PI * Math.min(1, u * 1.4)) : 0;
	// In the snap a solution's glow and flash are green.
	const glow_colour = e.snap ? C.win : C.glow;

	// The queens: settled ones on their squares, a moving one lifted above
	// the board with its shadow left below it.
	for (const q of B.queens) {
		const x = sx(q.x);
		let y = sy(q.row);
		if (e.victory) {
			// The victory lap: the queens hop in a wave, bottom row first,
			// three times over.
			const phase = u * 3.4 - q.row * 0.06;
			y -= sq * 0.28 * Math.max(0, math_sin(2 * Math.PI * (phase - Math.floor(phase)))) * (1 - ease((u - 0.85) / 0.15));
		}
		let jitter = 0;
		if (e.kind === "stuck" && q.row === e.row - 1) {
			// The queen that locked the board trembles.
			jitter = S.stuck.shake * sq * math_sin(2 * Math.PI * S.stuck.shakes * B.at.local * Math.max(1, e.speed)) * (1 - ease((u - 0.8) / 0.2));
		}
		if (q.lift > 0.001) {
			blob(out, x + sq / 2, y + sq * 0.8, sq * 0.32 * q.scale, sq * 0.09 * q.scale, 12, [0, 0, 0], 0.3 * q.alpha, LAYER_QUEENS, 0);
			queen(out, x + jitter, y - q.lift * sq, sq, 0.86 * q.scale, q.alpha, LAYER_LIFTED, C);
		} else {
			if (glow > 0) blob(out, x + sq / 2, y + sq / 2, sq * 0.55, sq * 0.55, 16, glow_colour, 0.5 * glow, LAYER_QUEENS, 1);
			queen(out, x + jitter, y, sq, 0.86 * q.scale, q.alpha, LAYER_QUEENS, C);
		}
	}

	// The family ghost: at a solution with an earlier one in its family, the
	// earlier queens appear and turn or flip onto these.
	// The snap drops it: there is no time to read it.
	if (e.kind === "solution" && e.earlier_cols !== null && !e.snap) ghost(out, e, u, L, n, C);
	// A solution's first instant: a flash of the board, green in the snap.
	if (e.kind === "solution") rect(out, L.left, L.top, L.left + L.side, L.top + L.side, glow_colour, (e.snap ? 0.45 : 0.25) * (1 - ease(u * (e.snap ? 2 : 5))), LAYER_FLASH);
	if (e.victory) confetti(out, u, width, height, C);
	return by_layer(out);
}

// A number in [0, 1) from an integer, the same every time (no Math.random).
function hash01(k) {
	const s = math_sin(k * 12.9898 + 78.233) * 43758.5453;
	return s - Math.floor(s);
}

// The victory lap's confetti: `CONFETTI` flakes falling from above the
// screen, each its own colour, drift and spin.
const CONFETTI = 90;
function confetti(out, u, width, height, C) {
	const colours = [C.glow, C.win, C.stuck, C.shine, [255, 255, 255]];
	const fade = 1 - ease((u - 0.85) / 0.15);
	for (let k = 0; k < CONFETTI; k++) {
		const fall = u * (1.1 + 0.6 * hash01(k * 3 + 1)) - 0.35 * hash01(k * 3 + 2);
		if (fall < 0) continue;
		const cx = width * hash01(k * 3) + width * 0.04 * math_sin(6 * fall + k);
		const cy = -20 + (height + 40) * fall;
		const size = 5 + 5 * hash01(k * 7);
		const ang = 9 * fall + k;
		const ca = math_cos(ang) * size;
		const sa = math_sin(ang) * size * 0.5;
		emit(out, [cx - ca, cy - sa, cx + sa, cy - ca * 0.3, cx + ca, cy + sa, cx - sa, cy + ca * 0.3], colours[k % colours.length], fade, LAYER_FLASH, 0);
	}
}

// The polygons in painter's order: by layer, and within a layer in the
// order they were made (a lifted queen's shadow is made beside it but
// painted under every queen).
function by_layer(polys) {
	const sorted = [];
	for (let layer = LAYER_BG; layer <= LAYER_FLASH; layer++) {
		for (const p of polys) {
			if (p.layer === layer) sorted.push(p);
		}
	}
	return sorted;
}

// The earlier solution's queens, from their own squares to these: a turn
// spins them about the board's middle; a mirror flips them over its axis,
// as a card turned over, the far side squeezed through the axis.
function ghost(out, e, u, L, n, C) {
	const tr = TURNS[e.turn];
	const p = ease((u - 0.15) / 0.6);
	const alpha = Math.min(1, u / 0.15) * (1 - ease((u - 0.8) / 0.2)) * 0.75;
	const mid = (n - 1) / 2;
	for (let row = 0; row < n; row++) {
		// In board units with the middle at 0: x right, y up.
		const x0 = e.earlier_cols[row] - mid;
		const y0 = row - mid;
		let x1 = x0;
		let y1 = y0;
		if (tr.axis < 0) {
			// A quarter turn takes (x, y) to (y, -x): clockwise as shown.
			const ang = -Math.PI / 2 * tr.rot * p;
			x1 = x0 * math_cos(ang) - y0 * math_sin(ang);
			y1 = x0 * math_sin(ang) + y0 * math_cos(ang);
		} else {
			// The axis's direction, and the part across it shrinks through 0.
			let ax = 0;
			let ay = 1;
			if (tr.axis === 1) { ax = 1; ay = 0; }
			if (tr.axis === 2) { ax = Math.sqrt(0.5); ay = Math.sqrt(0.5); }
			if (tr.axis === 3) { ax = Math.sqrt(0.5); ay = -Math.sqrt(0.5); }
			const along = x0 * ax + y0 * ay;
			const across = math_cos(Math.PI * p);
			x1 = along * ax + (x0 - along * ax) * across;
			y1 = along * ay + (y0 - along * ay) * across;
		}
		const gx = L.left + (x1 + mid) * L.sq;
		const gy = L.top + (n - 1 - (y1 + mid)) * L.sq;
		blob(out, gx + L.sq / 2, gy + L.sq / 2, L.sq * 0.34, L.sq * 0.34, 14, C.ghost, alpha * 0.6, LAYER_GHOST, 1);
		emit(out, placed(CROWN, gx, gy, L.sq, 0.7), C.ghost, alpha, LAYER_GHOST, 0);
	}
}

// ═══ The text over the picture ═══

function file_letter(col) {
	return "abcdefgh".charAt(col);
}

function square_name(col, row) {
	return file_letter(col) + String(row + 1);
}

// The speed shown, as ×1, ×2.5, ×40: one decimal under 10, whole above.
function speed_text(s) {
	if (s < 10) return "×" + String(Math.round(s * 10) / 10);
	return "×" + String(Math.round(s));
}

// The counters, the commentary line (`caption`, with its alpha) and the
// strap (a title and a line, with its alpha) at t.
function hud(t) {
	const P = plan();
	const S = P.story;
	const at = event_at(t);
	const e = at.event;
	const u = at.u;
	const fade = 1 - smooth((e.speed - S.caption_until) / S.caption_until);
	let caption = "";
	if (e.kind === "intro") caption = "One queen a row, none attacking another. Squares under attack are skipped.";
	if (e.kind === "place") caption = "Queen " + String(e.row + 1) + " takes the first safe square in its row, " + square_name(e.to, e.row) + ".";
	if (e.kind === "stuck") caption = "Row " + String(e.row + 1) + " has no safe square. Stuck: back up.";
	if (e.kind === "advance") caption = "Queen " + String(e.row + 1) + " moves on to its next safe square, " + square_name(e.to, e.row) + ".";
	if (e.kind === "remove") caption = "Queen " + String(e.row + 1) + " has no safe square left, so it comes off; the queen below moves on.";
	if (e.kind === "solution") caption = "Eight queens, none attacking. The search goes on from here.";
	if (e.kind === "final") caption = "";
	let strap = { title: "", line: "", alpha: 0 };
	const in_out = smooth(u / 0.12) * (1 - smooth((u - 0.88) / 0.12));
	if (e.kind === "intro") strap = { title: "EIGHT QUEENS", line: "every solution, by backtracking", alpha: in_out };
	if (e.kind === "stuck") strap = { title: "STUCK", line: "row " + String(e.row + 1) + ": nowhere safe", alpha: Math.min(1, u * 8) * (1 - smooth((u - 0.9) / 0.1)) };
	if (e.kind === "solution") {
		let line_text = "";
		if (e.earlier < 0) line_text = "a new family, " + String(e.family) + " of " + String(P.family_count);
		else line_text = TURNS[e.turn].name + " #" + String(e.earlier + 1);
		if (e.victory) line_text = "the first one! family 1 of " + String(P.family_count);
		// In the snap the strap comes with each flash and fades by the next.
		strap = { title: "SOLUTION " + String(e.number) + " OF 92", line: line_text, alpha: e.snap ? 1 - 0.7 * u : in_out };
	}
	if (e.kind === "final") strap = { title: "ALL 92", line: String(P.family_count) + " families, " + String(e.backtracks) + " backtracks", alpha: in_out };
	const fast = e.speed >= 2 ? Math.min(1, (e.speed - 2) / 2) : 0;
	return {
		solutions: e.solutions,
		of: 92,
		backtracks: e.backtracks,
		dead_ends: e.dead_ends,
		speed: speed_text(e.speed),
		fast: fast,
		caption: caption,
		caption_alpha: e.kind === "intro" ? 1 : fade,
		strap: strap,
	};
}

// The strip across the top: one cell a row, bottom row first, each the
// column its queen stands in (1 to 8) or "_" for none, as the board shows
// it at t. `state` marks a cell: "set", "empty", "changing" (the row the
// search is working on), "stuck" (the dead row) or "solved".
function strip(t) {
	const P = plan();
	const n = P.story.n;
	const B = board_at(t);
	const e = B.at.event;
	const cells = [];
	for (let r = 0; r < n; r++) {
		const col = B.columns[r];
		let state = col >= 0 ? "set" : "empty";
		if ((e.kind === "place" || e.kind === "advance" || e.kind === "remove") && r === e.row) state = "changing";
		if (e.kind === "stuck" && r === e.row) state = "stuck";
		if (e.kind === "solution" || (e.kind === "final" && col >= 0)) state = e.snap ? "won" : "solved";
		let text = col >= 0 ? String(col + 1) : "_";
		if (state === "stuck") text = "×";
		cells.push({ text: text, state: state });
	}
	return { cells: cells, text: cells.map((c) => c.text).join(" ") };
}

// A column 0 to 7 as three bits, the high bit first: 5 is "101".
function bits3(col) {
	return String(Math.floor(col / 4)) + String(Math.floor(col / 2) % 2) + String(col % 2);
}

// The running list of the solutions found by t, one line each in the order
// found; it holds as many as the counter says. A line is `number` ("#01")
// and `groups`, three bits a queen, bottom row first: 1 5 8 6 3 7 2 4, the
// columns 0 4 7 5 2 6 1 3, is 000 100 111 101 010 110 001 011, 24 bits.
// `text` is the line written out with a space between groups. The newest
// line flashes while its solution's beat runs: `flash` its strength, 0 to
// 1, and `colour` "gold" for the victory lap or "green" in the snap.
function ledger(t) {
	const P = plan();
	const at = event_at(t);
	const e = at.event;
	const lines = [];
	for (let k = 0; k < e.solutions; k++) {
		const groups = P.solutions[k].map((c) => bits3(c));
		const number = (k < 9 ? "#0" : "#") + String(k + 1);
		lines.push({ number: number, groups: groups, text: number + " " + groups.join(" ") });
	}
	const flashing = e.kind === "solution";
	return {
		header: "Each queen's column, 0 to 7, in 3 bits, bottom row first: 24 bits a solution.",
		lines: lines,
		flash: flashing ? 1 - ease(at.u) : 0,
		colour: flashing && e.snap ? "green" : "gold",
	};
}
