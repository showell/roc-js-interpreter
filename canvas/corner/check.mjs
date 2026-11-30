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
// KavaScript's math (canvas/campfire/math.js) in front of the core, as the
// page loads them.
const source = readFileSync(join(here, "../campfire/math.js"), "utf8") + "\n" + readFileSync(join(here, "../font/font.js"), "utf8") + "\n" + readFileSync(join(here, "corner.js"), "utf8");
const core = new Function(source + "\nreturn { KITS, tone, player_time, player_pos, frame, play, banner, overlay, stinger_at, timeline, ball_at, player_state, player_pose, human_head_mid, tilted };")();

const W = 960;
const H = 540;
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

const frames = times.map((t) => core.frame(t));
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

// The frame's cost is timed in CPU, not wall time: on a busy machine the
// wall clock counts other programs' turns too.
const started = process.cpuUsage();
const repeated = times.map((t) => core.frame(t));
const spent = process.cpuUsage(started);
const ms = (spent.user + spent.system) / 1000 / times.length;
check("deterministic: the same t gives the same frame", repeated.every((f, i) => JSON.stringify(f) === JSON.stringify(frames[i])));
const once = core.frame(2.6);
const looped = core.frame(2.6 + S.cycle);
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

// The header is the scorer's alone: his marker is a step behind him (on
// the side away from the goal) and lower, beaten in the air.
const mk = core.player_state(S.by.marker, S.header_at);
const mk_pose = core.player_pose(S.by.marker, S.header_at, mk, ball);
check("the scorer rises above his marker, who is behind him", mk.root.z > st.root.z + 0.3 && pose.pelvis.y > mk_pose.pelvis.y + 0.1,
	"the marker " + (mk.root.z - st.root.z).toFixed(2) + " m further from goal, " + (pose.pelvis.y - mk_pose.pelvis.y).toFixed(2) + " m lower");
const inside = (b) => b.z < 0 && b.z > -2.1 && Math.abs(b.x) < 3.66 - 0.12 && b.y > 0 && b.y < 2.44 - 0.12;
const at_goal = core.ball_at(S.goal_at);
const later = core.ball_at(S.loop - 0.01);
check("the ball is in the net at the goal time, and stays", inside(at_goal) && inside(later),
	"at " + S.goal_at + " s (" + at_goal.x.toFixed(2) + ", " + at_goal.y.toFixed(2) + ", " + at_goal.z.toFixed(2) + ")");
const before = core.ball_at(S.header_at - 0.01);
check("the ball is out of the goal before the header", before.z > 5, "z " + before.z.toFixed(2));

// The line-up: each man of the scoring side in his place, facing the fans.
const lined = S.lineup.order.map((name, i) => {
	const st = core.player_state(S.by[name], S.lineup.at + 0.6);
	const dx = st.root.x - (S.lineup.x + S.lineup.gap * i), dz = st.root.z - S.lineup.z;
	return Math.hypot(dx, dz) < 0.15 && st.facing.x * S.lineup.face[0] + st.facing.z * S.lineup.face[1] > 0.98;
});
check("the celebration ends in a line facing the fans", lined.every((ok) => ok), lined.filter((ok) => ok).length + " of " + lined.length + " in place, at " + (S.lineup.at + S.hold - S.start).toFixed(2) + " s");
// Wall times: `wall` for a time on the players' clock (which stands still
// through the disbelief beat), `wall_b` for one on the story's.
const wall = (p) => (p <= S.goal_at ? p : p + S.hold) - S.start;
const wall_b = (b) => b - S.start;
const silent = [];
for (let t = 0; t < S.banner_at; t += 0.05) if (core.banner(wall(t)).text !== "") silent.push(t);
check("no GOAL until a full second after the line-up", silent.length === 0 && S.banner_at - S.lineup.at >= 1 && core.banner(wall(S.banner_at + 0.05)).text.startsWith("GOAL"),
	"GOAL at " + wall(S.banner_at).toFixed(2) + " s, the line set at " + wall(S.lineup.at).toFixed(2) + " s");
const jog_start = core.player_state(S.scorer, S.banner_at - 0.05);
const jog_end = core.player_state(S.scorer, S.cut_at);
const toward = Math.hypot(S.jog_back.toward[0] - jog_end.root.x, S.jog_back.toward[1] - jog_end.root.z) < Math.hypot(S.jog_back.toward[0] - jog_start.root.x, S.jog_back.toward[1] - jog_start.root.z) - 5;
check("as GOAL starts they jog slowly back toward the halfway line", jog_start.speed < 0.2 && toward && jog_end.speed > 1.5 && jog_end.speed < 3.5, "the scorer at " + jog_end.speed.toFixed(1) + " m/s at the cut");
const before_score = core.overlay(wall_b(S.goal_at + 0.2));
const after_score = core.overlay(wall_b(S.goal_at + S.bug.score_after + 0.1));
const early = core.overlay(wall_b(S.goal_at + S.bug.score_after - 0.1));
check("the score bug reads 1-1, then 2-1 a second after the goal", before_score.score.join("-") === "1-1" && early.score.join("-") === "1-1" && after_score.score.join("-") === "2-1" && after_score.flash > 0,
	before_score.home + " " + before_score.score.join("-") + " " + before_score.away + ", then " + after_score.score.join("-") + " at " + wall_b(S.goal_at + S.bug.score_after).toFixed(2) + " s");
const c0 = core.overlay(0).clock, c1 = core.overlay(S.live_length + 3.2).clock;
const secs = (c) => Number(c.split(":")[0]) * 60 + Number(c.split(":")[1]);
check("the match clock starts at 91:23 +7 and never stops, through the replays", c0 === "91:23" && core.overlay(0).added === "+7" && secs(c1) - secs(c0) === Math.floor(S.live_length + 3.2), c0 + " to " + c1);
let badge_wrong = 0;
let sting_wrong = 0;
for (let t = 0; t < S.cycle; t += 0.05) {
	const o = core.overlay(t);
	const tl = core.timeline(t);
	if ((o.replay !== "") !== tl.replay) badge_wrong++;
	const near_cut = [0, 1].some((n) => Math.abs(t - (S.live_length + n * S.replay_length)) <= S.stinger / 2);
	if ((o.stinger >= 0) !== near_cut) sting_wrong++;
}
check("the replay badge shows in the replays and only there", badge_wrong === 0, badge_wrong + " wrong of " + Math.ceil(S.cycle / 0.05));
const covered = [0, 1].map((n) => {
	const f = core.frame(S.live_length + n * S.replay_length);
	return f.some((p) => p.layer === 8 && p.a === 1 && p.r === 12 && Math.max(p.pts[0], p.pts[6]) <= 0 && Math.min(p.pts[2], p.pts[4]) >= W);
});
check("a stinger plays over each cut into a replay, covering the screen at the cut", sting_wrong === 0 && covered.every((c) => c), "at " + S.live_length.toFixed(2) + " and " + (S.live_length + S.replay_length).toFixed(2) + " s");
const quiet = core.banner(wall(S.banner_at) - 0.05).text === "" && core.banner(S.live_length + 0.5).text === "";
const grown = core.banner(wall(S.goal_off) - 0.05).text;
// The disbelief beat: from the goal everyone stands where he was, the
// scorer's side then throws their hands up, and both replays end before it.
const D = S.disbelief;
let moved = 0;
for (const p of S.players) {
	const at = core.player_pos(p, core.player_time(S.goal_at));
	for (let b = S.goal_at; b <= S.goal_at + S.hold; b += 0.05) {
		const now = core.player_pos(p, core.player_time(b));
		if (Math.hypot(now.x - at.x, now.z - at.z) > 1e-9) moved++;
	}
}
const mate = S.by.decoy;
const up_b = S.goal_at + D.freeze + D.hands;
const mate_st = core.player_state(mate, core.player_time(up_b));
const mate_up = core.player_pose(mate, core.player_time(up_b), mate_st, core.ball_at(up_b), up_b);
const mate_still = core.player_pose(mate, core.player_time(S.goal_at + 0.05), mate_st, core.ball_at(S.goal_at + 0.05), S.goal_at + 0.05);
const replay_end = S.replay.to + S.replay.linger;
check("after the goal they freeze for " + D.freeze + " s, then hands up, then run; the replays end inside the freeze", moved === 0 && mate_up.hands.left.y > 0.85 && mate_still.hands.left.y < 0.6 && replay_end <= S.goal_at + D.freeze,
	"the beat from " + wall_b(S.goal_at).toFixed(2) + " to " + wall_b(S.goal_at + S.hold).toFixed(2) + " s, the replays end " + (replay_end - S.goal_at).toFixed(2) + " s after the goal");
check("GOAL waits for the celebration, grows its Ls, and is gone in the replay", quiet && grown === "GOA" + "L".repeat(20) + "!", grown);
const live = core.timeline(S.header_at - S.start);
const first = core.timeline(S.live_length + (S.header_at - S.replay.from) * S.replay.slow);
const second = core.timeline(S.live_length + S.replay_length + (S.header_at - S.replay.from) * S.replay.slow);
check("each replay is the same play, 3 times slower, from its own camera", !live.replay && first.shot === "far_side" && second.shot === "behind_net" && Math.abs(live.story - first.story) < 1e-9 && Math.abs(live.story - second.story) < 1e-9, "the header at " + first.story.toFixed(2) + " s of the story");
const ends = core.timeline(S.live_length + S.replay_length - 0.01);
const goal_wall = S.live_length + (S.goal_at - S.replay.from) * S.replay.slow;
const first_sting = S.live_length + S.replay_length - S.stinger / 2;
check("a replay ends as the ball goes in, lingering on the net before the stinger", Math.abs(ends.story - S.replay.to - S.replay.linger) < 0.01 && S.replay.to - S.goal_at < 0.2 && S.replay.linger < 0.6 && goal_wall < first_sting - 0.4,
	"the ball in at " + goal_wall.toFixed(2) + " s, the stinger from " + first_sting.toFixed(2) + " s");
// The walk-up: the ball in the taker's hands, set down on the arc, and the
// director's shots in order before the kick.
const carried = core.ball_at(S.start + 0.5);
const set_down = core.ball_at(S.taker.does.places + 0.6);
check("the taker carries the ball to the arc and sets it down before he steps back", carried.y > 0.8 && Math.hypot(carried.x - S.spot.x, carried.z - S.spot.z) > 2 && Math.abs(set_down.x - S.spot.x) < 1e-9 && Math.abs(set_down.y - S.spot.y) < 1e-9,
	"held " + carried.y.toFixed(2) + " m up, set down by " + wall_b(S.taker.does.places + 0.55).toFixed(2) + " s");
const shots_in_order = S.director.every((d, i) => i === 0 || d[0] > S.director[i - 1][0]) && S.director[0][0] <= S.start && S.director[S.director.length - 1][0] < S.kick_at - 0.5;
check("the director's walk-up: " + S.director.map((d) => d[1]).join(", "), shots_in_order, S.director.map((d) => wall(d[0]).toFixed(2) + " s").join(", "));
const corner_strap = core.overlay(wall((S.straps.corner[0] + S.straps.corner[1]) / 2)).strap;
const goal_strap = core.overlay(wall(S.goal_off + S.announce.fade + S.straps.goal_after + 1)).strap;
let strap_in_replay = 0;
let speed_seen = "";
for (let t = S.live_length; t < S.cycle; t += 0.1) {
	const o = core.overlay(t);
	const tl = core.timeline(t);
	if (o.strap.alpha > 0 && !(o.strap.title === "HEADER" && tl.shot === S.speed_strap.shot && tl.story > S.header_at)) strap_in_replay++;
	if (o.strap.title === "HEADER") speed_seen = o.strap.line;
}
const kmh = Number(speed_seen.split(" ")[0]);
check("the far-side replay gives the header's speed, after the contact, in a believable range", kmh > 50 && kmh < 100, speed_seen);
check("the lower-thirds: the corner, then the scorer once GOAL is gone, only the header's speed in the replays", corner_strap.title === "CORNER" && goal_strap.title === "GOAL" && core.banner(wall(S.goal_off + S.announce.fade + S.straps.goal_after)).text === "" && strap_in_replay === 0,
	goal_strap.line);
check("GOAL has gone, and the picture breathed, before the cut to the fans and the stinger", core.banner(wall(S.crowd_at)).text === "" && S.crowd_at - S.goal_off - S.announce.fade >= 1 && S.cut_at - S.crowd_at >= 2,
	"GOAL off at " + wall(S.goal_off).toFixed(2) + " s, the fans at " + wall(S.crowd_at).toFixed(2) + " s, the stinger at " + (S.live_length - S.stinger / 2).toFixed(2) + " s");
// The kits: ROC in the Roc logo's purple, 0x612BDE, as it shows where a face
// is lit at 1; CPP in red.
const hex = (c) => ((core.tone(c.r) << 16) | (core.tone(c.g) << 8) | core.tone(c.b)).toString(16).padStart(6, "0");
const roc = hex(core.KITS.home.shirt);
const cpp = core.KITS.away.shirt;
check("ROC wear the Roc logo's purple, CPP wear red", roc === "612bde" && hex(core.KITS.home.socks) === "612bde" && cpp.r > 0.4 && cpp.g < 0.1 && cpp.b < 0.1, "ROC #" + roc + ", CPP #" + hex(cpp));
const styled = S.players.filter((p) => p.does.looks);
check("the scorer alone has hair, red, and a beard", styled.length === 1 && styled[0] === S.scorer && styled[0].does.looks.hair[0] > 2 * styled[0].does.looks.hair[1], styled.map((p) => p.name).join(", "));
check("a frame is under 25 ms at 960 by 540", ms < 25, ms.toFixed(1) + " ms of CPU a frame under node");

console.log("check: " + passed + " of " + total + " passed");
process.exit(passed === total ? 0 : 1);
