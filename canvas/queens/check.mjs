// Runs Eight Queens' pure core (queens.js) under node and holds its
// behaviour: the search is the real one (92 distinct solutions in standard
// order, every queen safe where it lands, each the first or the next safe
// square), a stuck beat before every backtrack, the pace ramping, the
// families of solutions, the strip always matching the board, well-formed
// polygons in painter's order, and a frame quick enough. Prints one line a
// check, then `check: N of N passed`; exits 1 on any failure.
//
//   node canvas/queens/check.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
// The core's top-level functions, as the browser's classic script makes
// them globals, inside a function scope.
// KavaScript's math (the campfire's math.js) in front of the core, as the
// page loads them.
const source = readFileSync(join(here, "../campfire/math.js"), "utf8") + "\n" + readFileSync(join(here, "queens.js"), "utf8");
const core = new Function(source + "\nreturn { plan, search, is_safe, first_safe, turn_solution, event_at, board_at, frame, hud, strip, ledger, layout, ghost, LAYER_GHOST };")();

const W = 960;
const H = 600;
const P = core.plan();
const S = P.story;
const N = S.n;
const E = P.events;
const found = E.filter((e) => e.kind !== "intro" && e.kind !== "final");
let passed = 0;
let total = 0;
function check(name, ok, detail) {
	total++;
	if (ok) passed++;
	console.log((ok ? "PASS " : "FAIL ") + name + (detail ? ": " + detail : ""));
}
const fmt = (s) => s.toFixed(1) + " s";

// 1. The solutions: 92, distinct, each valid, in standard (lexicographic) order.
const sols = P.solutions;
const keys = sols.map((s) => s.join(""));
const valid = sols.every((s) => s.length === N && s.every((c, r) => core.is_safe(s, r, c)));
const ordered = keys.every((k, i) => i === 0 || keys[i - 1] < k);
// An independent count: every placement of one queen a row, tried whole.
let brute = 0;
const tryAll = (cols) => {
	if (cols.length === N) { brute++; return; }
	for (let c = 0; c < N; c++) if (cols.every((q, r) => q !== c && Math.abs(q - c) !== cols.length - r)) tryAll([...cols, c]);
};
tryAll([]);
check("92 distinct solutions, each valid, in standard order", sols.length === 92 && new Set(keys).size === 92 && valid && ordered && brute === 92 && keys[0] === "04752613",
	"the first " + sols[0].map((c) => c + 1).join(" ") + ", the last " + sols[91].map((c) => c + 1).join(" "));

// 2. Every event follows from the one before it, as a real search moves.
let broken = 0;
for (let i = 1; i < E.length; i++) {
	const a = E[i - 1].after.join(","), b = E[i].before.join(",");
	if (E[i].kind !== "intro" && E[i].kind !== "final" && E[i - 1].kind !== "intro" && a !== b) broken++;
}
let shape_bad = 0;
for (const e of found) {
	const b = e.before, a = e.after;
	if (e.kind === "place" && !(a.length === b.length + 1 && e.row === b.length && a[e.row] === e.to && a.slice(0, -1).join() === b.join())) shape_bad++;
	if (e.kind === "advance" && !(a.length === b.length && e.row === b.length - 1 && b[e.row] === e.from && a[e.row] === e.to && e.to > e.from)) shape_bad++;
	if (e.kind === "remove" && !(a.length === b.length - 1 && e.row === b.length - 1 && b[e.row] === e.from)) shape_bad++;
	if ((e.kind === "stuck" || e.kind === "solution") && a.join() !== b.join()) shape_bad++;
}
check("each event takes the board from the last one's: a place adds the top queen, an advance moves it on, a remove takes it off", broken === 0 && shape_bad === 0, found.length + " events, " + broken + " breaks, " + shape_bad + " misshapen");

// 3. Every placed queen is safe where it lands, and it is the first safe
// square (a place) or the next one after its last (an advance): attacked
// squares are skipped, never tried.
let unsafe = 0, skipped_safe = 0, removed_with_room = 0;
for (const e of found) {
	if (e.kind === "place" || e.kind === "advance") {
		if (!core.is_safe(e.before, e.row, e.to)) unsafe++;
		const from = e.kind === "place" ? 0 : e.from + 1;
		if (core.first_safe(e.before, e.row, from, N) !== e.to) skipped_safe++;
	}
	if (e.kind === "remove" && core.first_safe(e.before, e.row, e.from + 1, N) !== -1) removed_with_room++;
}
check("every queen is safe where it lands, on the first or next safe square; a queen comes off only with none left", unsafe === 0 && skipped_safe === 0 && removed_with_room === 0,
	found.filter((e) => e.kind === "place").length + " places, " + found.filter((e) => e.kind === "advance").length + " advances, " + found.filter((e) => e.kind === "remove").length + " removes");

// 4. In the search itself a stuck beat (or a solution) comes before every
// backtrack, and a stuck row truly has no safe square. The page shows every
// move of it, and drops only stuck beats, in the snap.
const raw = core.search(N, 92);
let unannounced = 0, false_stuck = 0;
for (let i = 0; i < raw.length; i++) {
	const e = raw[i];
	if (e.kind === "advance" || e.kind === "remove") {
		let j = i - 1;
		while (j >= 0 && raw[j].kind === "remove") j--;
		if (j < 0 || (raw[j].kind !== "stuck" && raw[j].kind !== "solution")) unannounced++;
	}
	if (e.kind === "stuck" && (e.row >= N || core.first_safe(e.before, e.row, 0, N) !== -1)) false_stuck++;
}
const snapped = E.filter((e) => e.snap);
const snap_start = snapped[0];
const dropped = raw.length - found.length;
const moves_of = (list) => list.filter((e) => e.kind !== "stuck").map((e) => e.kind + e.row + ":" + e.to).join();
check("a stuck beat (or a solution) comes before every backtrack in the search; the page shows every move and drops only stuck beats in the snap",
	unannounced === 0 && false_stuck === 0 && moves_of(raw) === moves_of(found) && found.filter((e) => e.kind === "stuck").every((e) => !e.snap),
	raw.filter((e) => e.kind === "stuck").length + " stuck beats, " + dropped + " dropped in the snap");

// 5. Before the snap a stuck beat shows before every backtrack on the page
// too, and stays visible: over a second at speed 1, never under its floor.
let unannounced_shown = 0;
for (let i = 0; i < found.length && !found[i].snap; i++) {
	const e = found[i];
	if (e.kind === "advance" || e.kind === "remove") {
		let j = i - 1;
		while (j >= 0 && found[j].kind === "remove") j--;
		if (j < 0 || (found[j].kind !== "stuck" && found[j].kind !== "solution")) unannounced_shown++;
	}
}
const stucks = found.filter((e) => e.kind === "stuck");
const short = stucks.filter((e) => e.dur < S.floor.stuck - 1e-9).length;
check("before the snap a stuck beat shows before every backtrack, over a second at speed 1 and never under " + S.floor.stuck + " s",
	unannounced_shown === 0 && short === 0 && stucks.filter((e) => e.speed === 1).every((e) => e.dur >= 1),
	stucks.length + " shown, the shortest " + Math.min(...stucks.map((e) => e.dur)).toFixed(2) + " s");

// 6. The pace, stretch by stretch.
const top_stuck = E.find((e) => e.kind === "stuck" && e.row === N - 1);
const iTop = E.indexOf(top_stuck);
const win = E.find((e) => e.kind === "solution");
const iWin = E.indexOf(win);
const iResumed = E.findIndex((e, i) => i > iWin && e.kind === "advance");
// A ramp never slows, and speeds up by at most 2 times a second of the page's clock.
const smooth_run = (from, to) => {
	for (let i = from + 1; i <= to; i++) if (E[i].speed < E[i - 1].speed - 1e-12 || E[i].speed / E[i - 1].speed > Math.pow(2, E[i - 1].dur) + 1e-9) return false;
	return true;
};
check("speed 1 through the first stuck beat in row 8, the top row", E.slice(0, iTop + 1).every((e) => e.speed === 1),
	"row 8's first stuck beat at " + fmt(top_stuck.start));
const warm_top = Math.max(...E.slice(iTop, iWin).map((e) => e.speed));
check("then a smooth ramp to x" + S.pace.warm_to + ", and the first solution within " + S.pace.first_by + " s",
	smooth_run(iTop, iWin - 1) && warm_top > S.pace.warm_to * 0.95 && win.start <= S.pace.first_by,
	"the first solution at " + fmt(win.start) + ", up to x" + warm_top.toFixed(1));
const others = E.filter((e) => e !== win && e.kind !== "final" && e.kind !== "intro");
check("the first solution is a victory lap, longer than every other beat", win.victory && others.every((e) => e.dur < win.dur), fmt(win.dur));
const after_win = E.slice(iWin + 1, iResumed + 1);
check("after it, speed 1 until the top queen has come off and the queen below has advanced",
	after_win.length >= 2 && after_win[0].kind === "remove" && after_win[0].row === N - 1 && after_win.every((e) => e.speed === 1 && !e.snap && e.dur >= S.beat[e.kind] - 1e-9) && E[iResumed].kind === "advance",
	after_win.map((e) => e.kind + " row " + (e.row + 1)).join(", ") + ", done at " + fmt(E[iResumed].start + E[iResumed].dur));
const iSnap = E.indexOf(snap_start);
check("then faster and faster to x" + S.pace.cap + ", snapping from x" + S.pace.snap_from + " to the end",
	smooth_run(iResumed, E.length - 2) && Math.abs(Math.max(...E.map((e) => e.speed)) - S.pace.cap) < 1e-9 && iSnap > iResumed && E.slice(iSnap, -1).every((e) => e.snap) && E.slice(0, iSnap).every((e) => !e.snap) && snap_start.speed >= S.pace.snap_from,
	"the snap from " + fmt(snap_start.start) + ", after solution " + snap_start.solutions);
let moving_in_snap = 0, flash_missing = 0, ghost_in_snap = 0;
for (const e of snapped) {
	if (core.board_at(e.start + e.dur * 0.5).queens.some((q) => q.moving || q.lift !== 0 || q.alpha !== 1)) moving_in_snap++;
	if (e.kind === "solution") {
		const f = core.frame(e.start + e.dur * 0.1, W, H);
		const C = S.colours.win;
		if (!f.some((p) => p.layer === 8 && p.r === C[0] && p.g === C[1] && p.b === C[2])) flash_missing++;
		if (f.some((p) => p.layer === core.LAYER_GHOST)) ghost_in_snap++;
	}
}
const snap_wins = snapped.filter((e) => e.kind === "solution");
check("in the snap the queens snap (no lift, slide or fade) and each solution is a green flash with no ghost",
	moving_in_snap === 0 && flash_missing === 0 && ghost_in_snap === 0 && snap_wins.length === 91 && snap_wins.every((e) => e.dur === S.pace.flash),
	snapped.length + " events, all " + snap_wins.length + " solutions after the first a green flash");
let gaps = 0;
for (let i = 1; i < E.length; i++) if (Math.abs(E[i].start - E[i - 1].start - E[i - 1].dur) > 1e-9) gaps++;
check("the events tile the loop end to end, and the loop runs 2 to 5 minutes", gaps === 0 && Math.abs(E[E.length - 1].start + E[E.length - 1].dur - P.cycle) < 1e-9 && P.cycle > 120 && P.cycle < 300,
	"the loop " + fmt(P.cycle) + ", the first stuck beat at " + fmt(stucks[0].start) + ", the first solution at " + fmt(E.find((e) => e.kind === "solution").start));

// 7. The families: twelve, and each later member is an earlier one turned
// or mirrored, as its strap says.
const sizes = {};
for (const f of P.families) sizes[f.family] = (sizes[f.family] || 0) + 1;
const counts = Object.values(sizes).sort((a, b) => a - b);
const turned_right = P.families.every((f, i) => f.earlier < 0 || core.turn_solution(f.turn, sols[f.earlier], N).join() === sols[i].join());
check("12 families: eleven of 8 and one of 4, each later member an earlier one turned or mirrored", P.family_count === 12 && counts.join() === "4,8,8,8,8,8,8,8,8,8,8,8" && turned_right);

// 8. The ghost lands: at the end of its turn, each ghost queen is on a
// queen of the solution. With the story's pace every solution after the
// first is in the snap, which drops the ghost, so it is drawn here on its
// own, for each of the 80 solutions that has one: a slower pace shows it.
const L = core.layout(W, H, N);
let ghosts_off = 0, ghosted = 0;
const ghostly = E.filter((x) => x.kind === "solution" && x.earlier >= 0);
for (const e of ghostly) {
	ghosted++;
	const drawn = [];
	core.ghost(drawn, e, 0.76, L, N, S.colours);
	const f = drawn.filter((p) => p.layer === core.LAYER_GHOST && p.add === 0);
	const spots = f.map((p) => {
		const xs = p.pts.filter((_, k) => k % 2 === 0), ys = p.pts.filter((_, k) => k % 2 === 1);
		return [Math.floor(((Math.min(...xs) + Math.max(...xs)) / 2 - L.left) / L.sq), N - 1 - Math.floor(((Math.min(...ys) + Math.max(...ys)) / 2 - L.top) / L.sq)];
	});
	if (spots.length !== N || !spots.every(([c, r]) => e.after[r] === c)) ghosts_off++;
}
check("each family ghost turns onto the solution's queens", ghosted === 80 && ghosts_off === 0, ghosted + " ghosts, " + ghosts_off + " off");

// 9. The strip always matches the board: a row with no queen is "_", a
// queen standing on its square is its column, and a moving queen's row
// shows the column it left or the one it is going to.
const times = [];
for (const e of E) for (const u of [0, 0.1, 0.3, 0.5, 0.7, 0.77, 0.79, 0.9, 0.999]) times.push(e.start + e.dur * u);
let mismatch = 0, first_bad = "";
for (const t of times) {
	const b = core.board_at(t);
	const s = core.strip(t);
	const e = b.at.event;
	for (let r = 0; r < N; r++) {
		const q = b.queens.find((x) => x.row === r);
		const cell = s.cells[r].text;
		let ok;
		if (s.cells[r].state === "stuck") ok = !q && cell === "×" && e.kind === "stuck" && r === e.row;
		else if (!q) ok = cell === "_";
		else if (!q.moving) ok = Number.isInteger(q.x) && cell === String(q.x + 1);
		else ok = cell === "_" || cell === String(e.from + 1) || cell === String(e.to + 1);
		if (!ok) { mismatch++; if (!first_bad) first_bad = "t " + t.toFixed(3) + " row " + r + ": " + s.text; }
	}
	if (s.text !== s.cells.map((c) => c.text).join(" ")) mismatch++;
}
const solved_strip = core.strip(E.find((e) => e.kind === "solution").start + 0.1);
check("the strip always matches the board", mismatch === 0 && solved_strip.text === "1 5 8 6 3 7 2 4" && solved_strip.cells.every((c) => c.state === "solved"), mismatch ? first_bad : times.length + " times, the first solution " + solved_strip.text);

// 9b. The list of solutions: as many lines as the counter says, each the
// solution found in that place, as 24 bits in eight groups of three, one a
// queen, bottom row first; at a solution its newest line is the board's,
// as the strip shows it, and flashes (green in the snap).
let ledger_bad = 0, ledger_first = "";
// Every tenth sampled time, and two in each solution's beat.
const ledger_times = times.filter((_, i) => i % 10 === 0);
for (const e of E) if (e.kind === "solution") ledger_times.push(e.start + e.dur * 0.1, e.start + e.dur * 0.9);
for (const t of ledger_times) {
	const l = core.ledger(t);
	const h = core.hud(t);
	const e = core.event_at(t).event;
	let ok = l.lines.length === h.solutions;
	l.lines.forEach((line, k) => {
		const bits = line.groups.join("");
		const cols = line.groups.map((g) => parseInt(g, 2));
		if (!(line.groups.length === N && line.groups.every((g) => g.length === 3 && [...g].every((b) => b === "0" || b === "1")) && bits.length === 24
			&& cols.join() === sols[k].join() && line.number === "#" + String(k + 1).padStart(2, "0") && line.text === line.number + " " + line.groups.join(" "))) ok = false;
	});
	if (e.kind === "solution") {
		const newest = l.lines[l.lines.length - 1];
		const shown = core.strip(t).cells.map((c) => Number(c.text) - 1).join();
		if (!newest || newest.groups.map((g) => parseInt(g, 2)).join() !== shown) ok = false;
		if (core.event_at(t).u < 0.5 && !(l.flash > 0 && l.colour === (e.snap ? "green" : "gold"))) ok = false;
	} else if (l.flash !== 0) ok = false;
	if (!ok) { ledger_bad++; if (!ledger_first) ledger_first = "t " + t.toFixed(3); }
}
const all = core.ledger(P.cycle - 0.5);
check("the list of solutions: one line a solution found, 24 bits in eight groups of 3, matching the counter and the board", ledger_bad === 0 && all.lines.length === 92 && all.lines[0].text === "#01 000 100 111 101 010 110 001 011",
	ledger_bad ? ledger_first : ledger_times.length + " times; " + all.lines[0].text + " ... " + all.lines[91].text);

// 10. The HUD: counters that only rise through the loop, a solution's strap.
let fell = 0;
let prev = null;
for (const t of times) {
	const h = core.hud(t);
	if (prev && (h.solutions < prev.solutions || h.backtracks < prev.backtracks)) fell++;
	prev = h;
}
const sevenE = E.find((e) => e.kind === "solution" && e.number === 7);
const seven = core.hud(sevenE.start + sevenE.dur / 2);
check("the counters only rise, and a solution's strap names it", fell === 0 && seven.strap.title === "SOLUTION 7 OF 92" && seven.solutions === 7 && core.hud(P.cycle - 1).strap.title === "ALL 92", seven.strap.title + ", " + seven.strap.line);

// 11. Well-formed polygons in painter's order.
const sample = [];
for (let t = 0; t < P.cycle; t += P.cycle / 400) sample.push(t);
for (const e of E.slice(0, 40)) sample.push(e.start + e.dur / 2);
const frames = sample.map((t) => core.frame(t, W, H));
let bad = 0, unordered = 0;
for (const f of frames) {
	for (let i = 0; i < f.length; i++) {
		const p = f[i];
		const nums = [...p.pts, p.r, p.g, p.b, p.a, p.depth, p.layer, p.add];
		if (!nums.every(Number.isFinite) || p.pts.length < 6 || p.pts.length % 2 !== 0) bad++;
		else if ([p.r, p.g, p.b].some((c) => c < 0 || c > 255 || c !== Math.round(c)) || p.a < 0 || p.a > 1 || (p.add !== 0 && p.add !== 1)) bad++;
		if (i > 0 && f[i - 1].layer > p.layer) unordered++;
	}
}
const sizesF = frames.map((f) => f.length);
check("every polygon finite and in range, in painter's order", bad === 0 && unordered === 0, "from " + Math.min(...sizesF) + " to " + Math.max(...sizesF) + " polygons");

// 12. The same t gives the same frame, and the loop comes round.
const again = core.frame(sample[37], W, H);
// Taken round the loop, t picks up a rounding error, so the frames are
// compared as sums.
const total_of = (f) => f.reduce((s, p) => s + p.pts.reduce((a, b) => a + b, 0) + p.r + p.g + p.b + p.a, 0);
const once = core.frame(12.3, W, H), looped = core.frame(12.3 + P.cycle, W, H);
const drift = once.length === looped.length ? Math.abs(total_of(once) - total_of(looped)) : Infinity;
check("deterministic, and the loop comes round", JSON.stringify(again) === JSON.stringify(frames[37]) && drift < 0.01, "sums apart by " + drift.toExponential(1));

// 13. The frame's cost, in CPU time.
const started = process.cpuUsage();
for (const t of sample) core.frame(t, W, H);
const spent = process.cpuUsage(started);
const ms = (spent.user + spent.system) / 1000 / sample.length;
check("a frame is well under 16 ms at 960 by 600", ms < 4, ms.toFixed(3) + " ms of CPU a frame under node");

console.log("check: " + passed + " of " + total + " passed");
process.exit(passed === total ? 0 : 1);
