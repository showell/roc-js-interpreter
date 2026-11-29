// Runs the corner kick's pure core (corner.js) under node over the whole
// play and holds its invariants: a polygon count in range, every number
// finite, colours in range, painter's order kept, the same t giving the
// same frame, the ball meeting the scorer's forehead at the header and in
// the net at the goal time, and a frame quick enough. Prints one line a
// check, then `check: N of N passed`; exits 1 on any failure.
//
//   node canvas/corner/check.mjs

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
// The core's top-level functions, as the browser's classic script makes
// them globals, inside a function scope (a vm context's globals are slow).
const source = readFileSync(join(here, "corner.js"), "utf8");
const core = new Function(source + "\nreturn { frame, play, banner, timeline, ball_at, player_state, player_pose, human_head_mid, tilted };")();

const W = 960;
const H = 600;
const S = core.play();
const times = [];
for (let t = 0; t < S.cycle; t += 0.25) times.push(t);
times.push(S.kick_at - S.start, S.header_at - S.start, S.goal_at - S.start, S.cycle * 3 + 2.6);
let passed = 0;
let total = 0;
function check(name, ok, detail) {
	total++;
	if (ok) passed++;
	console.log((ok ? "PASS " : "FAIL ") + name + (detail ? ": " + detail : ""));
}

const frames = times.map((t) => core.frame(t, W, H));
const counts = frames.map((f) => f.length);
check("polygon count in range", counts.every((n) => n > 1000 && n < 6500), "from " + Math.min(...counts) + " to " + Math.max(...counts));

let bad = 0;
for (const f of frames) {
	for (const p of f) {
		const nums = [...p.pts, p.r, p.g, p.b, p.a, p.depth, p.layer, p.add];
		if (!nums.every(Number.isFinite)) bad++;
		else if (p.pts.length < 6 || p.pts.length % 2 !== 0) bad++;
		else if ([p.r, p.g, p.b].some((c) => c < 0 || c > 255 || c !== Math.round(c))) bad++;
		else if (p.a < 0 || p.a > 1 || (p.add !== 0 && p.add !== 1)) bad++;
	}
}
check("every coordinate finite, every colour in range", bad === 0, bad + " bad polygons");

let unordered = 0;
for (const f of frames) {
	for (let i = 1; i < f.length; i++) {
		const a = f[i - 1];
		const b = f[i];
		if (a.layer > b.layer || (a.layer === b.layer && a.depth < b.depth)) unordered++;
	}
}
check("painter's order: layers rising, far before near", unordered === 0, unordered + " out of order");

const started = performance.now();
const repeated = times.map((t) => core.frame(t, W, H));
const ms = (performance.now() - started) / times.length;
check("deterministic: the same t gives the same frame", repeated.every((f, i) => JSON.stringify(f) === JSON.stringify(frames[i])));
const once = core.frame(2.6, W, H);
const looped = core.frame(2.6 + S.cycle, W, H);
// Taken round the loop, t picks up a rounding error, which can swap two
// polygons of equal depth; so the frames are compared as sums.
const total_of = (f) => f.reduce((s, p) => s + p.pts.reduce((a, b) => a + b, 0) + p.r + p.g + p.b, 0);
const drift = once.length === looped.length ? Math.abs(total_of(once) - total_of(looped)) : Infinity;
check("the broadcast loops: t and t + cycle give the same frame", drift < 0.01, once.length + " polygons, sums apart by " + drift.toExponential(1));

const spot = core.ball_at(S.kick_at - 0.5);
check("the ball waits at the corner arc", Math.abs(spot.x - S.ball.spot[0]) < 1e-9 && Math.abs(spot.z - S.ball.spot[1]) < 1e-9);

// The scorer's head at the header, as it is drawn (his eyes on the ball).
const ball = core.ball_at(S.header_at);
const st = core.player_state(S.scorer, S.header_at);
const pose = core.player_pose(S.scorer, S.header_at, st, ball);
const local = core.tilted(pose, core.human_head_mid(pose));
const turned = { x: local.x, y: local.y, z: local.z };
// the root's turn, as quat_rotate does it
const q = st.turn;
const tx = 2 * (q.y * turned.z - q.z * turned.y), ty = 2 * (q.z * turned.x - q.x * turned.z), tz = 2 * (q.x * turned.y - q.y * turned.x);
const head = {
	x: st.root.x + turned.x + q.w * tx + (q.y * tz - q.z * ty),
	y: st.root.y + turned.y + q.w * ty + (q.z * tx - q.x * tz),
	z: st.root.z + turned.z + q.w * tz + (q.x * ty - q.y * tx),
};
const gap = Math.hypot(ball.x - head.x, ball.y - head.y, ball.z - head.z);
check("the header: the ball touches the scorer's head", gap > 0.15 && gap < 0.3, "ball " + gap.toFixed(3) + " m from the head's middle, at " + ball.y.toFixed(2) + " m up");

const inside = (b) => b.z < 0 && b.z > -2.1 && Math.abs(b.x) < 3.66 - 0.12 && b.y > 0 && b.y < 2.44 - 0.12;
const at_goal = core.ball_at(S.goal_at);
const later = core.ball_at(S.loop - 0.01);
check("the ball is in the net at the goal time, and stays", inside(at_goal) && inside(later),
	"at " + S.goal_at + " s (" + at_goal.x.toFixed(2) + ", " + at_goal.y.toFixed(2) + ", " + at_goal.z.toFixed(2) + ")");
const before = core.ball_at(S.header_at - 0.01);
check("the ball is out of the goal before the header", before.z > 5, "z " + before.z.toFixed(2));

const quiet = core.banner(S.banner_at - S.start - 0.05).text === "" && core.banner(S.live_length + 0.5).text === "";
const grown = core.banner(S.cut_at - S.start - 0.05).text;
check("GOAL waits for the celebration, grows its Ls, and is gone in the replay", quiet && grown === "GOA" + "L".repeat(20) + "!", grown);
const live = core.timeline(S.header_at - S.start);
const first = core.timeline(S.live_length + (S.header_at - S.replay.from) * S.replay.slow);
const second = core.timeline(S.live_length + S.replay_length + (S.header_at - S.replay.from) * S.replay.slow);
check("each replay is the same play, 3 times slower, from its own camera", !live.replay && first.shot === "far_side" && second.shot === "behind_net" && Math.abs(live.story - first.story) < 1e-9 && Math.abs(live.story - second.story) < 1e-9, "the header at " + first.story.toFixed(2) + " s of the story");
const ends = core.timeline(S.live_length + S.replay_length - 0.01);
check("a replay ends as the ball goes in", Math.abs(ends.story - S.replay.to) < 0.01 && S.replay.to - S.goal_at < 0.2, "at " + ends.story.toFixed(2) + " s, the goal at " + S.goal_at.toFixed(2));
check("a frame is under 25 ms at 960 by 600", ms < 25, ms.toFixed(1) + " ms a frame under node");

console.log("check: " + passed + " of " + total + " passed");
process.exit(passed === total ? 0 : 1);
