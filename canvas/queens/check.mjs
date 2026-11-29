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
const source = readFileSync(join(here, "queens.js"), "utf8");
const core = new Function(source + "\nreturn { plan, search, is_safe, first_safe, turn_solution, event_at, board_at, frame, hud, strip, layout, LAYER_GHOST };")();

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

// 4. A stuck beat (or a solution) comes before every backtrack, and a stuck
// row truly has no safe square.
let unannounced = 0, false_stuck = 0;
for (let i = 0; i < found.length; i++) {
	const e = found[i];
	if ((e.kind === "advance" || e.kind === "remove") && i > 0) {
		let j = i - 1;
		while (j >= 0 && found[j].kind === "remove") j--;
		if (j < 0 || (found[j].kind !== "stuck" && found[j].kind !== "solution")) unannounced++;
	}
	if (e.kind === "stuck" && (e.row >= N || core.first_safe(e.before, e.row, 0, N) !== -1)) false_stuck++;
}
const stucks = found.filter((e) => e.kind === "stuck");
check("a stuck beat (or a solution) comes before every backtrack; a stuck row has no safe square", unannounced === 0 && false_stuck === 0, stucks.length + " stuck beats");

// 5. The stuck beat stays visible at every speed: the first ones last over
// a second, and none is shorter than its floor.
const short = stucks.filter((e) => e.dur < S.floor.stuck - 1e-9).length;
check("the stuck beat lasts over a second at first and never under " + S.floor.stuck + " s", short === 0 && stucks.slice(0, S.pace.slow_stucks).every((e) => e.dur >= 1),
	"the first " + fmt(stucks[0].dur) + ", the shortest " + Math.min(...stucks.map((e) => e.dur)).toFixed(2) + " s");

// 6. The pace: speed 1 through the first backtracks, then a smooth ramp,
// never slowing, up to its cap; the loop's whole length is watchable.
let slower = 0, jump = 0;
for (let i = 1; i < E.length; i++) {
	if (E[i].speed < E[i - 1].speed - 1e-12) slower++;
	if (E[i].speed / E[i - 1].speed > 1.05) jump++;
}
const top = Math.max(...E.map((e) => e.speed));
const first_fast = E.find((e) => e.speed >= 10);
check("the pace holds at 1 through " + S.pace.slow_stucks + " dead ends, then ramps smoothly to x" + S.pace.cap, slower === 0 && jump === 0 && stucks.slice(0, S.pace.slow_stucks).every((e) => e.speed === 1) && Math.abs(top - S.pace.cap) < 1e-9,
	"x10 from " + fmt(first_fast.start) + ", x" + S.pace.cap + " from " + fmt(E.find((e) => e.speed >= S.pace.cap - 1e-9).start));
let gaps = 0;
for (let i = 1; i < E.length; i++) if (Math.abs(E[i].start - E[i - 1].start - E[i - 1].dur) > 1e-9) gaps++;
const sol_beats = E.filter((e) => e.kind === "solution").map((e) => e.dur);
check("the solution beats shrink by number, the first the longest, none under " + S.floor.solution + " s",
	sol_beats[0] === S.beat.solution && sol_beats.every((d, i) => d >= S.floor.solution && (i === 0 || d <= sol_beats[i - 1])),
	"the first " + fmt(sol_beats[0]) + ", the tenth " + fmt(sol_beats[9]) + ", the last " + fmt(sol_beats[91]));
check("the events tile the loop end to end, and the loop runs 4 to 7 minutes", gaps === 0 && Math.abs(E[E.length - 1].start + E[E.length - 1].dur - P.cycle) < 1e-9 && P.cycle > 240 && P.cycle < 420,
	"the loop " + fmt(P.cycle) + ", the first stuck beat at " + fmt(stucks[0].start) + ", the first solution at " + fmt(E.find((e) => e.kind === "solution").start));

// 7. The families: twelve, and each later member is an earlier one turned
// or mirrored, as its strap says.
const sizes = {};
for (const f of P.families) sizes[f.family] = (sizes[f.family] || 0) + 1;
const counts = Object.values(sizes).sort((a, b) => a - b);
const turned_right = P.families.every((f, i) => f.earlier < 0 || core.turn_solution(f.turn, sols[f.earlier], N).join() === sols[i].join());
check("12 families: eleven of 8 and one of 4, each later member an earlier one turned or mirrored", P.family_count === 12 && counts.join() === "4,8,8,8,8,8,8,8,8,8,8,8" && turned_right);

// 8. The ghost lands: at the end of its turn, each ghost queen is on a
// queen of the solution.
const L = core.layout(W, H, N);
let ghosts_off = 0, ghosted = 0;
for (const e of E.filter((x) => x.kind === "solution" && x.earlier >= 0)) {
	ghosted++;
	const f = core.frame(e.start + e.dur * 0.76, W, H).filter((p) => p.layer === core.LAYER_GHOST && p.add === 0);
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
