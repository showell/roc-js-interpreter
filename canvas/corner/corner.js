// A corner kick, headed in: a pure core, no DOM, no Math.random, no Map.
// Its sin, cos, tan, atan2, exp, pow and log are KavaScript's own
// (math_sin and the rest, kava/lib/math.kava), from canvas/campfire/math.js,
// which every loader puts in front of it, as campfire.js's do.
// `frame(t, width, height)` gives the polygons to paint at `t` seconds, in
// screen space and painter's order, each { pts, r, g, b, a, add, layer,
// depth } as campfire.js gives them. `banner(t)` gives the announcer's GOAL
// and `overlay(t)` the score bug, the replay badge and the stinger's word,
// for the page to print. The broadcast loops: the live play, then two
// replays, each brought in by a stinger.
//
// ═══ THE STORY OF THE PLAY: edit this part ═══
//
// Everything the play does is said here; every primitive is below it. The
// pitch is in metres: x runs along the goal line (the goal's middle at 0,
// the corner flag at x = 34), z runs out from the goal line into the
// pitch, and the net is behind it, at negative z. A path is a list of
// [seconds, x, z]: a player is at each place at its time and runs smoothly
// between them. `team` is "home" (red, attacking), "away" (blue) or
// "keeper". Times are seconds from the start of the loop.
//
// Why a function: the story is read by code further down, and a top-level
// `var` holding it would run before the functions' own `var`s (colours,
// sizes) are set. A function declaration is hoisted, so `story()` can sit
// here at the top and is called once, by `frame`, when everything is set.
function story() {
	return {
		start: -7.2, // the taker walks the ball to the flag; the box jostles while he waits
		loop: 9.6, // the story's last time; the live play is cut before it
		kick_at: 1.2, // the taker's boot meets the ball at the flag
		header_at: 2.55, // the scorer's forehead meets it; his jump is timed to this
		goal_at: 2.9, // the ball is over the line, in the net: it snaps off his head
		celebrate_at: 3.15,
		// The beat after the ball goes in: nobody can believe it. Every player
		// stands frozen where he was for `freeze` seconds (the camera holds
		// too), then for `hands` more the scorer's side throw their hands up
		// and the other side put theirs on their heads, still rooted; only then
		// does the play go on, and they run to the scorer. All the times after
		// the goal are on the players' clock, which stands still for the beat.
		disbelief: { freeze: 0.5, hands: 0.45 },
		// The walk-up: the taker carries the ball to the arc and sets it down
		// at `places` (see his `does`), steps back and waits. The director's
		// shots before the kick, each from its time: on the taker, tight on
		// the jostling in the box, over the taker's shoulder as he waits, and
		// the wide shot that holds the run-up and the kick.
		director: [[-7.2, "taker"], [-3.9, "box"], [-1.9, "taker_close"], [-0.75, "wide"]],
		// Lower-thirds: the corner as the taker walks up, and the scorer's
		// strap once GOAL has gone (`number` his shirt, `how` the finish; the
		// minute is the clock's at the goal).
		straps: { corner: [-6.4, -4.0], goal_after: 0.5, goal_for: 3.2, number: 9, how: "header" },
		// The times above are written at a real corner's pace; the ball's
		// flight, from the kick to the net, plays `flight_stretch` times slower,
		// and every time after the kick moves with it.
		flight_stretch: 2,
		// The celebration ends in a line: the scoring side side by side in
		// front of their fans, `gap` metres apart from (`x`, `z`) along the goal
		// line in `order`, facing `face` (toward the stand behind the goal),
		// all in place at `at`. The director cuts to a camera in front of them
		// `cut_before` seconds earlier, to watch the line form.
		lineup: { at: 9.8, x: 21.2, z: 1.9, gap: 1.15, face: [0, -1], cut_before: 1.6,
			order: ["screener", "far_runner", "decoy", "scorer", "taker", "edge_home"] },
		// The announcer waits `pause` seconds after the line is formed, in
		// silence; then GOAL, its Ls growing for `grow` seconds, held for
		// `hold`, and the replays follow. As GOAL starts the line breaks up and
		// jogs back toward the halfway line (`toward`, x and z) at `jog` m/s,
		// one man `stagger` seconds after the next.
		// After it GOAL fades out over `fade`; the camera stays on the jog back
		// for `breathe`, then cuts to the fans for `crowd` before the stinger.
		announce: { pause: 1.6, grow: 3.6, hold: 1.4, fade: 0.6, breathe: 1.6, crowd: 2.8 },
		jog_back: { speed: 2.3, toward: [0, 52.5], stagger: 0.15 },
		// The score bug: the teams, the score before the goal, the match clock
		// at the loop's start (never stopped; it runs on through the replays),
		// the added time shown, and how long after the goal the 2 goes up.
		bug: { home: "ROC", away: "CPP", before: [1, 1], clock: [91, 23], added: 7, score_after: 1.0 },
		// A replay is announced by a stinger: colour bands wiping across the
		// screen for `stinger` seconds of the broadcast's clock, the cut
		// hidden at its middle.
		stinger: 1.1,
		// The analyst's pen, in the first replay: the scorer's run since
		// `from` drawn on the grass behind him, rings under him and his marker.
		pen: { shot: "far_side", from: 0.9, who: "scorer", lost: "marker" },
		// In that replay, once the ball is off his head, a strap gives the
		// header's speed at a real pace, measured from the play itself.
		speed_strap: { shot: "far_side", after: 0.05 },
		// Each replay runs from `from` to the moment the ball is in the net,
		// `slow` times slower: first from the far side, the ball coming at us,
		// then from behind the net. It lingers `linger` seconds of the story
		// past the goal, still slowed, as the net bulges, before the stinger.
		replay: { from: 0.7, slow: 3, linger: 0.3, shots: ["far_side", "behind_net"] },
		ball: { spot: [33.55, 0.45], peak: 4.6, curl: 1.7, drag: 0.8 },
		aim: [-2.7, 0.55, -0.3], // where in the goal the header goes
		keeper_late: 0.1, // how long after the header the keeper dives
		players: [
			// The attack, in red.
			who("taker", "home", [[-7.2, 27.6, 7.3], [-5.3, 33.29, 0.75], [-4.4, 33.29, 0.75], [-1.9, 37.3, 4.1], [-0.7, 37.3, 4.1], [0, 36.4, 2.8], [0.5, 35.8, 2.1], [1.2, 33.95, 0.55], [2.0, 32.8, 1.9], [4.5, 28.5, 4.2], [8.2, 24.5, 4.4]], { kicks: true, places: -5.0 }),
			who("scorer", "home", [[-7.2, -0.4, 10.2], [-5.4, -1.2, 11.6], [-3.9, -0.7, 10.8], [-2.6, -1.6, 11.9], [-1.6, -1.9, 11.4], [-0.8, -2.8, 12.2], [0, -3.2, 12.6], [0.9, -4.6, 13.4], [1.55, -3.9, 12.1], [2.2, -1.5, 8.9], [2.55, -0.8, 8.1], [3.2, 2.5, 8.8], [4.4, 10, 9], [6.2, 18.5, 6.4], [8.6, 24, 3.6]],
				// The scorer, red hair and beard: the only man on the pitch with
				// either, so he can be picked out; fair-skinned, of average height.
				{ heads_it: true, looks: { skin: [0.8, 0.58, 0.46], hair: [0.58, 0.15, 0.03] } }),
			who("decoy", "home", [[-7.2, 2.4, 8.8], [-5.0, 1.6, 9.9], [-3.2, 0.9, 9.2], [-1.6, 1.2, 9.6], [-0.7, 1.9, 10.4], [0, 2.2, 10.2], [0.8, 3.0, 10.6], [1.35, 4.6, 7.6], [2.05, 5.4, 3.0], [2.7, 5.2, 2.2], [3.6, 7.5, 4.0], [5.2, 15, 5.4], [8.6, 23, 2.8]], { jumps: 1.98 }),
			who("far_runner", "home", [[-7.2, -4.4, 9.6], [-4.6, -5.2, 8.9], [-1.6, -5.6, 8.4], [-0.6, -6.2, 9.0], [0, -6.4, 9.2], [1.4, -6.8, 8.0], [2.35, -5.2, 4.2], [3.1, -4.2, 3.8], [4.8, 3, 6.4], [8.6, 21.5, 4.4]], {}),
			who("screener", "home", [[-7.2, 2.0, 3.6], [-4.8, 1.5, 3.0], [-1.6, 1.1, 2.6], [-0.8, 0.7, 2.0], [0, 0.5, 1.7], [2.1, 0.7, 1.9], [3.3, 1.8, 3.2], [6, 13, 5.4], [8.4, 19, 4.6]], {}),
			who("edge_home", "home", [[-7.2, 4.6, 18.4], [-3, 5.8, 17.6], [0, 6.4, 17.2], [1.6, 7.2, 15.6], [3, 8.4, 14.2], [6, 17, 8.4], [8.4, 21, 6]], {}),
			// The defence, in blue. A shadow follows another player `lag`
			// seconds behind, offset `side` metres (goal-side), from `from`
			// to `to`; `slips` is how much later he is by the header. The scorer's
			// marker is beaten: he trails a step behind him, on the side away from
			// the goal, and jumps too late, so the scorer rises above him.
			who("marker", "away", [[0, -2.6, 11.7], [3.0, -0.6, 7.6], [4.6, -1.2, 9.4], [9.6, -2.4, 10.4]],
				{ shadow: { who: "scorer", lag: 0.14, slips: 0.45, side: [0.75, 0.55], from: 0, to: 2.9 }, jumps: 2.5, grabs: { who: "scorer", from: -3.5, to: 1.45 } }),
			who("decoy_marker", "away", [[0, 1.7, 9.4], [2.9, 4.6, 2.4], [4.5, 4.2, 4.6], [9.6, 3.0, 6.5]],
				{ shadow: { who: "decoy", lag: 0.2, slips: 0.1, side: [-0.5, -0.7], from: 0, to: 2.9 }, jumps: 1.96, grabs: { who: "decoy", from: -0.9, to: 1.15 } }),
			who("post_man", "away", [[0, 3.95, 0.45], [9.6, 3.95, 0.5]], {}),
			who("zonal_a", "away", [[-7.2, 1.9, 6.8], [-4.2, 1.6, 6.4], [-1.6, 1.3, 6.2], [-0.7, 0.8, 5.9], [0, 0.6, 5.6], [1.9, 0.9, 5.2], [2.6, 0.1, 5.8], [5, -1.2, 7.2], [9.6, -1.6, 7.6]], {}),
			who("zonal_b", "away", [[-7.2, -2.4, 6.4], [-3.4, -2.9, 5.9], [0, -3.2, 5.6], [2.3, -2.8, 6.0], [3.2, -3.4, 6.4], [9.6, -4.4, 8.0]], {}),
			who("edge_away", "away", [[-7.2, 3.0, 17.6], [-2.8, 2.2, 17.0], [0, 1.8, 16.8], [2, 0.8, 15.2], [9.6, -0.4, 14.6]], {}),
			// The keeper, who dives (late) toward where the header goes.
			who("keeper", "keeper", [[-7.2, 0.6, 1.4], [-4.6, -0.2, 1.2], [-1.6, -0.5, 1.1], [-0.6, 0.0, 0.9], [0, 0.2, 0.9], [1.3, 0.9, 0.8], [2.4, 0.3, 0.7], [9.6, 0.3, 0.7]], { dives: true }),
		],
		// Shoves in the box: the first leans in, the second is knocked off balance.
		pushes: [
			push("marker", "scorer", -3.5), push("scorer", "marker", -3.0), push("decoy_marker", "decoy", -2.75),
			push("keeper", "screener", -3.3), push("screener", "keeper", -2.5), push("zonal_a", "decoy", -2.2),
			push("marker", "scorer", -1.25), push("scorer", "marker", -0.75), push("decoy_marker", "decoy", -1.05),
			push("keeper", "screener", -0.95), push("screener", "keeper", -0.45), push("zonal_b", "far_runner", -0.55),
			push("marker", "scorer", 0.4), push("marker", "scorer", 0.95), push("scorer", "marker", 1.35),
			push("decoy_marker", "decoy", 0.6), push("screener", "keeper", 0.7), push("keeper", "screener", 1.1),
			push("zonal_a", "screener", 1.6),
		],
	};
}
function who(name, team, path, does) { return { name: name, team: team, path: path, does: does }; }
function push(from, to, at) { return { from: from, to: to, at: at }; }

// ═══ The primitives: nothing below here needs editing to change the play ═══
//
// Copied byte for byte from canvas/campfire/campfire.js, each section marked
// with its lines there, so a shared module can take them out of both
// later. Scene-specific code is below them, in functions of its own; the
// copies call names each scene defines for itself: `shade`, `MESHES`,
// `EXPOSURE`, `SKY_KEYS`, `NEAR` and the `LAYER_` numbers.

// ── shared with campfire.js, verbatim (its lines 16-71): Vec3 and Quat ──

// ── Vec3 (linalg/Vec3.roc) ──

function vec3(x, y, z) { return { x: x, y: y, z: z }; }
function vec3_add(a, b) { return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z }; }
function vec3_sub(a, b) { return { x: a.x - b.x, y: a.y - b.y, z: a.z - b.z }; }
function vec3_scale(a, k) { return { x: a.x * k, y: a.y * k, z: a.z * k }; }
function vec3_mul(a, b) { return { x: a.x * b.x, y: a.y * b.y, z: a.z * b.z }; }
function vec3_dot(a, b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
function vec3_cross(a, b) {
	return { x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x };
}
function vec3_length(a) { return Math.sqrt(vec3_dot(a, a)); }
function vec3_normalize(a) {
	var n = vec3_length(a);
	if (n === 0) return { x: 0, y: 0, z: 0 };
	return { x: a.x / n, y: a.y / n, z: a.z / n };
}
function vec3_lerp(a, b, s) {
	return { x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s, z: a.z + (b.z - a.z) * s };
}

// ── Quat (linalg/Quat.roc): unit quaternions, mul(a, b) applies b first ──

function quat_identity() { return { x: 0, y: 0, z: 0, w: 1 }; }
function quat_from_axis_angle(axis, angle) {
	var half = angle / 2;
	var s = math_sin(half);
	var n = vec3_normalize(axis);
	return { x: n.x * s, y: n.y * s, z: n.z * s, w: math_cos(half) };
}
function quat_from_yaw(yaw) { return quat_from_axis_angle(vec3(0, 1, 0), yaw); }
function quat_mul(a, b) {
	return {
		x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
		y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
		z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
		w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
	};
}
function quat_conjugate(q) { return { x: -q.x, y: -q.y, z: -q.z, w: q.w }; }
function quat_between(a, b) {
	var w = 1 + vec3_dot(a, b);
	if (w < 0.000001) {
		var side = Math.abs(a.x) < 0.9 ? vec3(1, 0, 0) : vec3(0, 0, 1);
		var axis = vec3_normalize(vec3_cross(a, side));
		return { x: axis.x, y: axis.y, z: axis.z, w: 0 };
	}
	var c = vec3_cross(a, b);
	var n = Math.sqrt(c.x * c.x + c.y * c.y + c.z * c.z + w * w);
	return { x: c.x / n, y: c.y / n, z: c.z / n, w: w / n };
}
function quat_rotate(v, q) {
	var u = { x: q.x, y: q.y, z: q.z };
	var t = vec3_scale(vec3_cross(u, v), 2);
	return vec3_add(v, vec3_add(vec3_scale(t, q.w), vec3_cross(u, t)));
}

// ── shared with campfire.js, verbatim (its lines 73-76): colours ──

// ── Colours ──

function rgb(r, g, b) { return { r: r, g: g, b: b }; }
var BLACK = { r: 0, g: 0, b: 0 };

// ── shared with campfire.js, verbatim (its lines 78-87): Room's primitives ──

// ── Room.roc: primitives set down, figures, easing curves ──

// The primitives, each a unit shape about its middle: a cube of side 1, a
// sphere of diameter 1, a cylinder and a cone of diameter 1 and height 1
// along y.
var CUBE = 0;
var SPHERE = 1;
var CYLINDER = 2;
var CONE = 3;


// ── shared with campfire.js, verbatim (its lines 96-149): Room's draws and easing curves ──

// A Draw: a primitive at `pos`, sized `scale`, turned `rot`, its `tint`
// lit by the dusk and the fire, plus its own `glow`.
function room_piece(shape, pos, size, rot, colour) {
	return { shape: shape, pos: pos, scale: size, rot: rot, tint: colour, glow: BLACK, layer: LAYER_SCENE };
}
function room_block(pos, size, colour) { return room_piece(CUBE, pos, size, quat_identity(), colour); }
function room_rod(shape, a, b, width, colour) {
	var span = vec3_sub(b, a);
	var middle = vec3_scale(vec3_add(a, b), 0.5);
	return room_piece(shape, middle, vec3(width, vec3_length(span), width),
		quat_between(vec3(0, 1, 0), vec3_normalize(span)), colour);
}
function room_lamp_glow(shape, pos, size, rot, glow) {
	var draw = room_piece(shape, pos, size, rot, BLACK);
	draw.glow = glow;
	return draw;
}
function draw_moved(draw, pos, scale, rot) {
	return { shape: draw.shape, pos: pos, scale: scale, rot: rot, tint: draw.tint, glow: draw.glow, layer: draw.layer };
}
function room_placed(root, turn, draws) {
	var out = [];
	for (var i = 0; i < draws.length; i++) {
		var d = draws[i];
		out.push(draw_moved(d, vec3_add(root, quat_rotate(d.pos, turn)), d.scale, quat_mul(turn, d.rot)));
	}
	return out;
}
function room_grown(k, draws) {
	var out = [];
	for (var i = 0; i < draws.length; i++) {
		var d = draws[i];
		out.push(draw_moved(d, vec3_scale(d.pos, k), vec3_scale(d.scale, k), d.rot));
	}
	return out;
}
function room_facing_turn(facing) {
	return quat_between(vec3(0, 0, 1), vec3_normalize(vec3(facing.x, 0, facing.z)));
}
function room_figure(root, facing, draws) { return room_placed(root, room_facing_turn(facing), draws); }
function room_scale(c, k) { return { r: c.r * k, g: c.g * k, b: c.b * k }; }
function clamp01(t) { return Math.max(0, Math.min(1, t)); }
function room_smooth(t) { var c = clamp01(t); return c * c * (3 - 2 * c); }
function room_ease(t) { var c = clamp01(t); return c * c * c * (c * (c * 6 - 15) + 10); }
function room_cycle(t, every) { return t - every * Math.floor(t / every); }

// Lists joined, as Roc's List.join.
function join(lists) {
	var out = [];
	for (var i = 0; i < lists.length; i++) {
		for (var j = 0; j < lists[i].length; j++) out.push(lists[i][j]);
	}
	return out;
}

// ── shared with campfire.js, verbatim (its lines 210-213): CampCrew's eased window ──

// A share rising over `fade_in` from `from` and falling to 0 at `to`.
function crew_window(into, w) {
	return Math.min(room_smooth((into - w.from) / w.fade_in), room_smooth((w.to - into) / w.fade_out));
}

// ── shared with campfire.js, verbatim (its lines 453-463): WorkRobot's two-bone IK ──

// A two-bone limb from `from` toward `to`: its joint, bent toward `pole`.
function robot_bend(from, to, bone, pole) {
	var span = vec3_sub(to, from);
	var reach = Math.min(vec3_length(span), 1.98 * bone);
	var along = vec3_normalize(span);
	var pole_along = vec3_scale(along, vec3_dot(pole, along));
	var out = vec3_normalize(vec3_sub(pole, pole_along));
	var rise = Math.sqrt(bone * bone - 0.25 * reach * reach);
	var middle = vec3_add(from, vec3_scale(along, 0.5 * reach));
	return { joint: vec3_add(middle, vec3_scale(out, rise)), end: vec3_add(from, vec3_scale(along, reach)) };
}

// ── shared with campfire.js, verbatim (its lines 734-743): the seeded hash ──

// A 32-bit integer hash (lowbias32), the seeded PRNG: [0, 1).
function mix32(x) {
	x = x | 0;
	x ^= x >>> 16;
	x = Math.imul(x, 0x7feb352d);
	x ^= x >>> 15;
	x = Math.imul(x, 0x846ca68b);
	x ^= x >>> 16;
	return (x >>> 0) / 4294967296;
}

// ── shared with campfire.js, verbatim (its lines 915-919): the camera's frame ──

// A world point in the camera's frame: x right, y up, z ahead.
function camera_view(cam, p) {
	var d = vec3_sub(p, cam.eye);
	return vec3(vec3_dot(d, cam.right), vec3_dot(d, cam.up), vec3_dot(d, cam.forward));
}

// ── shared with campfire.js, verbatim (its lines 947-951): tone ──

// A linear channel to a 0..255 screen value: exposure, a soft shoulder, gamma.
function tone(c) {
	var v = math_pow(1 - math_exp(-Math.max(0, c) * EXPOSURE), 1 / 2.2);
	return Math.round(255 * v);
}

// ── shared with campfire.js, verbatim (its lines 953-1027): meshes ──

// ── Meshes: each primitive's faces, as flat [x, y, z, ...] lists ──

function mesh_cube() {
	var faces = [];
	var h = 0.5;
	faces.push([h, -h, -h, h, h, -h, h, h, h, h, -h, h]);
	faces.push([-h, -h, -h, -h, -h, h, -h, h, h, -h, h, -h]);
	faces.push([-h, h, -h, -h, h, h, h, h, h, h, h, -h]);
	faces.push([-h, -h, -h, h, -h, -h, h, -h, h, -h, -h, h]);
	faces.push([-h, -h, h, h, -h, h, h, h, h, -h, h, h]);
	faces.push([-h, -h, -h, -h, h, -h, h, h, -h, h, -h, -h]);
	return faces;
}
function mesh_sphere(around, rings) {
	var faces = [];
	for (var ring = 0; ring < rings; ring++) {
		var a0 = Math.PI * ring / rings - Math.PI / 2;
		var a1 = Math.PI * (ring + 1) / rings - Math.PI / 2;
		for (var s = 0; s < around; s++) {
			var b0 = 2 * Math.PI * s / around;
			var b1 = 2 * Math.PI * (s + 1) / around;
			var face = [];
			if (ring > 0) {
				mesh_push_sphere_point(face, a0, b0);
				mesh_push_sphere_point(face, a0, b1);
			} else {
				mesh_push_sphere_point(face, a0, b0);
			}
			if (ring < rings - 1) {
				mesh_push_sphere_point(face, a1, b1);
				mesh_push_sphere_point(face, a1, b0);
			} else {
				mesh_push_sphere_point(face, a1, b0);
			}
			faces.push(face);
		}
	}
	return faces;
}
function mesh_push_sphere_point(face, lat, lon) {
	face.push(0.5 * math_cos(lat) * math_cos(lon), 0.5 * math_sin(lat), 0.5 * math_cos(lat) * math_sin(lon));
}
function mesh_cylinder(around, top) {
	var faces = [];
	var cap_top = [];
	var cap_bottom = [];
	for (var s = 0; s < around; s++) {
		var b0 = 2 * Math.PI * s / around;
		var b1 = 2 * Math.PI * (s + 1) / around;
		var x0 = 0.5 * math_cos(b0), z0 = 0.5 * math_sin(b0), x1 = 0.5 * math_cos(b1), z1 = 0.5 * math_sin(b1);
		if (top > 0) faces.push([x0, -0.5, z0, x1, -0.5, z1, x1 * top, 0.5, z1 * top, x0 * top, 0.5, z0 * top]);
		else faces.push([x0, -0.5, z0, x1, -0.5, z1, 0, 0.5, 0]);
		cap_bottom.push(x0, -0.5, z0);
		if (top > 0) cap_top.push(x0 * top, 0.5, z0 * top);
	}
	faces.push(cap_bottom);
	if (top > 0) faces.push(cap_top);
	return faces;
}

// Each face with its outward normal and its middle, worked out once, so a
// face turned away from the eye is culled before its corners are moved.
function mesh_faces(faces) {
	var out = [];
	for (var f = 0; f < faces.length; f++) {
		var pts = faces[f];
		var n = pts.length / 3;
		var cx = 0, cy = 0, cz = 0;
		for (var i = 0; i < n; i++) { cx += pts[3 * i]; cy += pts[3 * i + 1]; cz += pts[3 * i + 2]; }
		var normal = newell_normal(pts);
		if (normal.x * cx + normal.y * cy + normal.z * cz < 0) normal = vec3_scale(normal, -1);
		out.push({ pts: pts, nx: normal.x, ny: normal.y, nz: normal.z, cx: cx / n, cy: cy / n, cz: cz / n });
	}
	return out;
}

// ── shared with campfire.js, verbatim (its lines 1031-1130): painting a face ──

// ── Painting: a face to a screen polygon ──

// Clips a polygon in the camera's frame (flat [x, y, z, ...]) to z >= NEAR
// (Sutherland-Hodgman against one plane).
function clip_near(view) {
	var out = [];
	var n = view.length / 3;
	for (var i = 0; i < n; i++) {
		var j = (i + 1) % n;
		var az = view[3 * i + 2];
		var bz = view[3 * j + 2];
		if (az >= NEAR) out.push(view[3 * i], view[3 * i + 1], az);
		if ((az >= NEAR) !== (bz >= NEAR)) {
			var s = (NEAR - az) / (bz - az);
			out.push(view[3 * i] + (view[3 * j] - view[3 * i]) * s, view[3 * i + 1] + (view[3 * j + 1] - view[3 * i + 1]) * s, NEAR);
		}
	}
	return out;
}

// A polygon of world points `world` (flat), painted `colour` (linear), into
// `out`; dropped when it lies behind the eye or off the screen.
function emit_polygon(cam, world, colour, alpha, add, layer, out) {
	var view = new Array(world.length);
	var depth = 0;
	var n = world.length / 3;
	var r = cam.right, u = cam.up, f = cam.forward, e = cam.eye;
	for (var i = 0; i < world.length; i += 3) {
		var dx = world[i] - e.x, dy = world[i + 1] - e.y, dz = world[i + 2] - e.z;
		view[i] = dx * r.x + dy * r.y + dz * r.z;
		view[i + 1] = dx * u.x + dy * u.y + dz * u.z;
		view[i + 2] = dx * f.x + dy * f.y + dz * f.z;
		depth += view[i + 2];
	}
	var clipped = clip_near(view);
	if (clipped.length < 9) return;
	var pts = [];
	var off_left = true, off_right = true, off_top = true, off_bottom = true;
	for (var k = 0; k < clipped.length; k += 3) {
		var sx = cam.width / 2 + clipped[k] * cam.focal / clipped[k + 2];
		var sy = cam.height / 2 - clipped[k + 1] * cam.focal / clipped[k + 2];
		pts.push(sx, sy);
		if (sx >= 0) off_left = false;
		if (sx <= cam.width) off_right = false;
		if (sy >= 0) off_top = false;
		if (sy <= cam.height) off_bottom = false;
	}
	if (off_left || off_right || off_top || off_bottom) return;
	out.push({ pts: pts, r: tone(colour.r), g: tone(colour.g), b: tone(colour.b), a: alpha, add: add, layer: layer, depth: depth / n });
}

// Turns the point (x, y, z) by `q`, adds `at`, and writes it into `out`
// at `i`: Quat.rotate without its records, for the inner loop.
function rotate_into(out, i, x, y, z, q, at) {
	var tx = 2 * (q.y * z - q.z * y);
	var ty = 2 * (q.z * x - q.x * z);
	var tz = 2 * (q.x * y - q.y * x);
	out[i] = at.x + x + q.w * tx + (q.y * tz - q.z * ty);
	out[i + 1] = at.y + y + q.w * ty + (q.z * tx - q.x * tz);
	out[i + 2] = at.z + z + q.w * tz + (q.x * ty - q.y * tx);
}

// A Draw's faces: the backs culled, the rest turned, lit and painted. A
// normal goes through the scale's inverse, so a squashed sphere's faces
// still face out.
function emit_draw(cam, draw, light, out) {
	var faces = MESHES[draw.shape];
	var s = draw.scale;
	if (s.x === 0 || s.y === 0 || s.z === 0) return;
	var middle = [0, 0, 0];
	var normal = [0, 0, 0];
	var zero = vec3(0, 0, 0);
	for (var f = 0; f < faces.length; f++) {
		var face = faces[f];
		rotate_into(middle, 0, face.cx * s.x, face.cy * s.y, face.cz * s.z, draw.rot, draw.pos);
		rotate_into(normal, 0, face.nx / s.x, face.ny / s.y, face.nz / s.z, draw.rot, zero);
		var toward = (middle[0] - cam.eye.x) * normal[0] + (middle[1] - cam.eye.y) * normal[1] + (middle[2] - cam.eye.z) * normal[2];
		if (toward >= 0) continue;
		var local = face.pts;
		var world = new Array(local.length);
		for (var i = 0; i < local.length; i += 3) {
			rotate_into(world, i, local[i] * s.x, local[i + 1] * s.y, local[i + 2] * s.z, draw.rot, draw.pos);
		}
		var n = vec3_normalize(vec3(normal[0], normal[1], normal[2]));
		emit_polygon(cam, world, shade(draw.tint, draw.glow, n, vec3(middle[0], middle[1], middle[2]), light, cam.eye), 1, 0, draw.layer, out);
	}
}

// A polygon's unit normal by Newell's method, whatever its winding.
function newell_normal(world) {
	var nx = 0, ny = 0, nz = 0;
	var n = world.length / 3;
	for (var i = 0; i < n; i++) {
		var j = (i + 1) % n;
		nx += (world[3 * i + 1] - world[3 * j + 1]) * (world[3 * i + 2] + world[3 * j + 2]);
		ny += (world[3 * i + 2] - world[3 * j + 2]) * (world[3 * i] + world[3 * j]);
		nz += (world[3 * i] - world[3 * j]) * (world[3 * i + 1] + world[3 * j + 1]);
	}
	return vec3_normalize(vec3(nx, ny, nz));
}

// ── shared with campfire.js, verbatim (its lines 1154-1178): the sky's gradient ──
// One change from the copy: campfire's `SKY_KEYS` table is renamed here
// `DUSK_SKY_KEYS`, since this scene declares its own `SKY_KEYS` (the
// afternoon's, further down) and a second `var` of one name is refused.
// `sky_colour_at` reads `SKY_KEYS`, the afternoon's, as it always did here.

// The dusk sky's colour (0..255) `down` of the way from the zenith to the
// horizon: night blue overhead, through violet, to the afterglow.
var DUSK_SKY_KEYS = [[4, 6, 18], [12, 14, 36], [30, 24, 56], [70, 40, 60], [118, 62, 52]];
function sky_colour_at(down) {
	var at = clamp01(down) * (SKY_KEYS.length - 1);
	var i = Math.min(SKY_KEYS.length - 2, Math.floor(at));
	var s = at - i;
	var a = SKY_KEYS[i];
	var b = SKY_KEYS[i + 1];
	return [Math.round(a[0] + (b[0] - a[0]) * s), Math.round(a[1] + (b[1] - a[1]) * s), Math.round(a[2] + (b[2] - a[2]) * s)];
}

function emit_sky(cam, out) {
	var ahead = vec3_normalize(vec3(cam.forward.x, 0, cam.forward.z));
	var far = camera_view(cam, vec3_add(cam.eye, vec3_scale(ahead, 1000)));
	var horizon = cam.height / 2 - far.y * cam.focal / far.z;
	var top = Math.min(-1, horizon - 700);
	var count = 24;
	for (var i = 0; i < count; i++) {
		var y0 = top + (horizon + 8 - top) * i / count;
		var y1 = top + (horizon + 8 - top) * (i + 1) / count;
		var c = sky_colour_at((i + 0.5) / count);
		out.push({ pts: [0, y0, cam.width, y0, cam.width, y1 + 1, 0, y1 + 1], r: c[0], g: c[1], b: c[2], a: 1, add: 0, layer: LAYER_SKY, depth: -i });
	}
}

// ── shared with campfire.js, verbatim (its lines 1233-1262): painter's order ──

// ── Painter's order: a bottom-up merge sort of the polygons ──

// Whether polygon `a` is painted before `b`: lower layers first, and
// within a layer the farther first.
function poly_before(a, b) {
	if (a.layer !== b.layer) return a.layer < b.layer;
	return a.depth >= b.depth;
}

function painter_sort(polys) {
	var from = polys.slice();
	var to = new Array(polys.length);
	for (var width = 1; width < from.length; width *= 2) {
		for (var lo = 0; lo < from.length; lo += 2 * width) {
			var mid = Math.min(lo + width, from.length);
			var hi = Math.min(lo + 2 * width, from.length);
			var i = lo, j = mid, k = lo;
			while (i < mid && j < hi) {
				if (poly_before(from[i], from[j])) to[k++] = from[i++];
				else to[k++] = from[j++];
			}
			while (i < mid) to[k++] = from[i++];
			while (j < hi) to[k++] = from[j++];
		}
		var swap = from;
		from = to;
		to = swap;
	}
	return from;
}

// ═══ Ours: the corner kick's own code, below the copies from campfire.js ═══

// ── Layers, axes, meshes and the light ──

// The layers, painted in this order; within a layer, far before near.
var LAYER_SKY = 0;
var LAYER_STAND = 1;
var LAYER_CROWD = 2;
var LAYER_GROUND = 3;
var LAYER_LINES = 4;
var LAYER_SHADOW = 5;
var LAYER_SCENE = 6;
var LAYER_FADE = 7;
var LAYER_WIPE = 8;

var X_AXIS = vec3(1, 0, 0);
var Z_AXIS = vec3(0, 0, 1);
var UP_AXIS = vec3(0, 1, 0);
var LEFT = 1;
var RIGHT = -1;

// campfire.js's four primitives, then two of ours: a six-sided limb (a
// cylinder cheap enough for every arm and leg) and a rounder head.
var LIMB = 4;
var HEAD_SHAPE = 5;
var MESHES = [mesh_faces(mesh_cube()), mesh_faces(mesh_sphere(8, 4)), mesh_faces(mesh_cylinder(10, 1)), mesh_faces(mesh_cylinder(8, 0)),
	mesh_faces(mesh_cylinder(6, 1)), mesh_faces(mesh_sphere(9, 5))];

var FIELD_OF_VIEW = 0.55;
var NEAR = 0.1;
var EXPOSURE = 0.95;
var SKY_KEYS = [[52, 92, 160], [78, 118, 182], [112, 148, 198], [150, 176, 210], [182, 198, 214]];

// An afternoon: a sky light from above and the sun low over the near
// stand, behind the camera's right shoulder.
var SUN_DIR = vec3_normalize(vec3(0.45, 0.8, -0.35));
var SKY_LIGHT = rgb(0.5, 0.55, 0.65);
var SUNLIGHT = rgb(1.25, 1.15, 0.95);
var HAZE = rgb(0.55, 0.62, 0.7);
var LIGHT = { sun: SUN_DIR };

// The linear colour of a surface of `tint` facing `n` at `p`, plus `glow`:
// emit_draw's light, for a sunny pitch instead of the campfire's dusk.
function shade(tint, glow, n, p, light, eye) {
	var sky = 0.45 + 0.25 * n.y;
	var sun = Math.max(0, vec3_dot(n, light.sun));
	var c = rgb(
		tint.r * (SKY_LIGHT.r * sky + SUNLIGHT.r * sun) + glow.r,
		tint.g * (SKY_LIGHT.g * sky + SUNLIGHT.g * sun) + glow.g,
		tint.b * (SKY_LIGHT.b * sky + SUNLIGHT.b * sun) + glow.b);
	var haze = 1 - math_exp(-vec3_length(vec3_sub(p, eye)) / 600);
	return rgb(c.r + (HAZE.r - c.r) * haze, c.g + (HAZE.g - c.g) * haze, c.b + (HAZE.b - c.b) * haze);
}

// A fixed pseudo-random number from 0 to 1 for the integer `seed`.
function hash01(seed) { return mix32(Math.imul(seed + 1, 0x9e3779b1)); }

// ── The story, read once ──

var PLAY = null;
var GOAL_HALF = 3.66;
var GOAL_HIGH = 2.44;
var BALL_SIZE = 0.24;

function play() {
	if (PLAY !== null) return PLAY;
	var s = story();
	stretched(s);
	s.by = {};
	s.scorer = null;
	s.keeper = null;
	for (var i = 0; i < s.players.length; i++) {
		var p = s.players[i];
		p.index = i;
		s.by[p.name] = p;
		if (p.does.heads_it) s.scorer = p;
		if (p.does.dives) s.keeper = p;
		if (p.does.kicks) s.taker = p;
	}
	s.spot = vec3(s.ball.spot[0], BALL_SIZE / 2, s.ball.spot[1]);
	s.aim_at = vec3(s.aim[0], s.aim[1], s.aim[2]);
	s.dive_at = s.header_at + s.keeper_late;
	// The broadcast's clock: the live play from the start to the cut after
	// GOAL, then each replay slowed, then round again. GOAL waits for the
	// line-up and the pause after it.
	s.banner_at = s.lineup.at + s.announce.pause;
	s.goal_off = s.banner_at + s.announce.grow + s.announce.hold;
	s.crowd_at = s.goal_off + s.announce.fade + s.announce.breathe;
	s.cut_at = s.crowd_at + s.announce.crowd;
	s.loop = Math.max(s.loop, s.cut_at + 0.1);
	lined_up(s);
	var guess = path_at(s.scorer.path, s.header_at);
	s.guess_contact = vec3(guess.x, 2.45, guess.z);
	s.chord = flat_dir(vec3_sub(s.guess_contact, s.spot), X_AXIS);
	PLAY = s;
	for (var j = 0; j < s.players.length; j++) s.players[j].phases = gait_table(s.players[j]);
	s.contact = header_contact();
	s.hold = s.disbelief.freeze + s.disbelief.hands;
	s.live_length = s.cut_at + s.hold - s.start;
	s.replay.to = s.goal_at + 0.12;
	s.replay_length = (s.replay.to + s.replay.linger - s.replay.from) * s.replay.slow;
	s.cycle = s.live_length + s.replay_length * s.replay.shots.length;
	return s;
}

// The line-up and the jog back for each of the scorer's side: a last key
// on his path, his place in the line at `lineup.at`, where he stands facing
// the fans until GOAL (his own `jog_from`, a stagger after the man before
// him); then a path of its own, `jog`, off toward the halfway line, still
// going at the cut. Two paths, so each starts and ends at rest.
function lined_up(s) {
	var L = s.lineup;
	var J = s.jog_back;
	for (var i = 0; i < L.order.length; i++) {
		var p = s.by[L.order[i]];
		var x = L.x + L.gap * i;
		var z = L.z;
		var dir = flat_dir(vec3(J.toward[0] - x, 0, J.toward[1] - z), Z_AXIS);
		var go = s.banner_at + J.stagger * i;
		var ramp = 0.5 * J.speed;
		p.jog_from = go;
		p.path.push([L.at, x, z]);
		p.jog = [[go, x, z]];
		for (var k = 1; k <= 17; k += 2) {
			var run = ramp + J.speed * (k - 1);
			p.jog.push([go + k, x + dir.x * run, z + dir.z * run]);
		}
	}
}

// The players' clock at story time `b`: the story's own until the ball
// goes in, then still for the disbelief beat, then behind it by the beat.
// The players, the live camera, GOAL and the straps run on it; the ball,
// the net, the crowd and the score run on the story's.
function player_time(b) {
	var S = PLAY;
	if (b <= S.goal_at) return b;
	if (b < S.goal_at + S.hold) return S.goal_at;
	return b - S.hold;
}

// Where the broadcast is at wall-clock `t`: the story's time and the shot
// ("live", or a replay's camera), and how far into its shot it is.
function timeline(t) {
	var S = play();
	var w = room_cycle(t, S.cycle);
	if (w < S.live_length) return { story: S.start + w, shot: "live", replay: false, wall: w };
	var r = w - S.live_length;
	var n = Math.min(S.replay.shots.length - 1, Math.floor(r / S.replay_length));
	var into = r - n * S.replay_length;
	return { story: S.replay.from + into / S.replay.slow, shot: S.replay.shots[n], replay: true, wall: w };
}

// The announcer's banner at wall-clock `t`: GOAL with one L more at a time,
// its "!" once the Ls are done; empty before the banner's time and in the replay.
var GOAL_LS = 20;
function banner(t) {
	var S = play();
	var tl = timeline(t);
	var since = player_time(tl.story) - S.banner_at;
	if (tl.replay || since < 0) return { text: "", alpha: 0 };
	var ls = 1 + Math.min(GOAL_LS - 1, Math.floor(since / S.announce.grow * (GOAL_LS - 1)));
	// It gives way to the replay's stinger as the bands come in.
	// Held, it fades, and the picture breathes before the replays.
	var going = room_smooth((player_time(tl.story) - S.goal_off) / S.announce.fade);
	if (going >= 1) return { text: "", alpha: 0 };
	return { text: "GOA" + "L".repeat(ls) + (since >= S.announce.grow ? "!" : ""), alpha: Math.min(1, since / 0.1) * (1 - going) };
}

// What the broadcast lays over the picture at wall-clock `t`, for the page
// to print: the score bug (the match clock, which never stops, the added
// time, the teams and the score, its 2 flashing as it goes up), the replay
// badge that takes the score's place in a replay (empty live), and the
// stinger's progress (from 0 to 1 while one plays, else -1) with its word's
// alpha. The stinger's bands are polygons in `frame`.
var REPLAY_NAMES = { far_side: "FAR SIDE", behind_net: "BEHIND THE GOAL" };
function overlay(t) {
	var S = play();
	var tl = timeline(t);
	var B = S.bug;
	var secs = B.clock[0] * 60 + B.clock[1] + Math.floor(tl.wall);
	var ss = secs % 60;
	var since = tl.story - S.goal_at - B.score_after;
	var up = tl.replay || since >= 0;
	var u = stinger_at(tl.wall);
	// The lower-third: the corner as it is taken, the scorer once GOAL has gone.
	var R = S.straps;
	var minute = function (at) { var m = Math.floor((B.clock[0] * 60 + B.clock[1] + Math.floor(at - S.start)) / 60) + 1; return "90+" + (m - 90) + "'"; };
	var strap = { title: "", line: "", alpha: 0 };
	var SP = S.speed_strap;
	if (tl.replay && tl.shot === SP.shot && tl.story >= S.header_at + SP.after) {
		var off = crew_window(tl.story, { from: S.header_at + SP.after, to: S.replay.to + S.replay.linger, fade_in: 0.08, fade_out: 0.06 });
		strap = { title: "HEADER", line: header_speed() + " km/h", alpha: off };
	}
	if (!tl.replay) {
		var pt = player_time(tl.story);
		var corner = crew_window(pt, { from: R.corner[0], to: R.corner[1], fade_in: 0.35, fade_out: 0.35 });
		var goal_from = S.goal_off + S.announce.fade + R.goal_after;
		var scored = crew_window(pt, { from: goal_from, to: goal_from + R.goal_for, fade_in: 0.35, fade_out: 0.35 });
		if (corner > 0) strap = { title: "CORNER", line: B.home + " · " + minute(S.start), alpha: corner };
		if (scored > 0) strap = { title: "GOAL", line: B.home + " · No. " + R.number + " · " + R.how + " · " + minute(S.goal_at), alpha: scored };
	}
	return {
		strap: strap,
		clock: Math.floor(secs / 60) + ":" + (ss < 10 ? "0" : "") + ss,
		added: "+" + B.added,
		home: B.home,
		away: B.away,
		score: [B.before[0] + (up ? 1 : 0), B.before[1]],
		flash: tl.replay ? 0 : crew_window(since, { from: 0, to: 2.4, fade_in: 0.05, fade_out: 1.2 }),
		replay: tl.replay ? REPLAY_NAMES[tl.shot] : "",
		replay_blink: tl.replay && tl.wall % 1 < 0.6,
		stinger: u,
		stinger_word: u < 0 ? 0 : crew_window(u, { from: 0.34, to: 0.74, fade_in: 0.08, fade_out: 0.1 }),
	};
}

// The header's speed in km/h, at a real pace: from the forehead to where
// the ball crosses the line, over the time it takes before the flight is
// slowed for the broadcast.
function header_speed() {
	var S = PLAY;
	var crossing = ball_at(S.goal_at);
	var metres = vec3_length(vec3_sub(crossing, S.contact));
	var seconds = (S.goal_at - S.header_at) / S.flight_stretch;
	return Math.round(metres / seconds * 3.6);
}

// How far through a stinger the broadcast is at `wall` seconds into its
// cycle (0 to 1), or -1 when none is playing. One plays over each cut into
// a replay, the cut at its middle.
function stinger_at(wall) {
	var S = PLAY;
	for (var n = 0; n < S.replay.shots.length; n++) {
		var cut = S.live_length + n * S.replay_length;
		var u = (wall - cut) / S.stinger + 0.5;
		if (u >= 0 && u <= 1) return u;
	}
	return -1;
}

// The stinger: three slanted bands, red, gold and navy, wipe in from the
// left one after another until the navy covers the screen, then leave to
// the right, navy first, and a ball spins in the middle while it is covered.
var STING_BANDS = [[196, 22, 30], [255, 198, 28], [12, 22, 50]];
function emit_stinger(u, width, height, out) {
	var k = 0.45 * height;
	var x_at = function (s) { return -k + (width + 2 * k) * room_ease(s); };
	for (var i = 0; i < STING_BANDS.length; i++) {
		var front = x_at((u - 0.07 * i) / 0.32);
		var back = x_at((u - 0.54 - 0.07 * (STING_BANDS.length - 1 - i)) / 0.32);
		if (front - back < 0.5) continue;
		var c = STING_BANDS[i];
		out.push({ pts: [back + k / 2, 0, front + k / 2, 0, front - k / 2, height, back - k / 2, height],
			r: c[0], g: c[1], b: c[2], a: 1, add: 0, layer: LAYER_WIPE, depth: 10 - i });
	}
	var show = crew_window(u, { from: 0.3, to: 0.7, fade_in: 0.08, fade_out: 0.08 });
	if (show <= 0) return;
	var cx = width / 2 - 0.16 * height;
	var cy = height / 2;
	var r = 0.09 * height * (0.6 + 0.4 * show);
	var spin = 9 * u;
	var disc = [];
	var patch = [];
	for (var j = 0; j < 16; j++) {
		var a = spin + 2 * Math.PI * j / 16;
		disc.push(cx + r * math_cos(a), cy + r * math_sin(a));
	}
	for (var m = 0; m < 5; m++) {
		var b = spin + 2 * Math.PI * m / 5;
		patch.push(cx + 0.42 * r * math_cos(b), cy + 0.42 * r * math_sin(b));
	}
	out.push({ pts: disc, r: 240, g: 240, b: 236, a: show, add: 0, layer: LAYER_WIPE, depth: 2 });
	out.push({ pts: patch, r: 14, g: 14, b: 18, a: show, add: 0, layer: LAYER_WIPE, depth: 1 });
}

// The analyst's pen, drawn on the grass in the first replay: the scorer's
// run since `pen.from` as a dashed yellow trail, a yellow ring under him,
// a red ring under his marker and a dashed white line between them, the
// gap he made. It all fades once the ball is headed.
var PEN_YELLOW = rgb(1.0, 0.78, 0.04);
var PEN_WHITE = rgb(0.95, 0.95, 0.95);
var PEN_RED = rgb(1.0, 0.3, 0.25);
function emit_pen(cam, t, out) {
	var S = PLAY;
	var P = S.pen;
	var ink = room_smooth((t - P.from) / 0.3) * (1 - room_smooth((t - S.header_at - 0.15) / 0.35));
	if (ink <= 0.004) return;
	var who = S.by[P.who];
	var step = 0.06;
	var last = player_pos(who, P.from);
	var n = 0;
	for (var s = P.from + step; s <= t; s += step) {
		var at = player_pos(who, s);
		if (n % 2 === 0) emit_line(cam, vec3(last.x, 0.03, last.z), vec3(at.x, 0.03, at.z), 4, PEN_YELLOW, 0.9 * ink, LAYER_SHADOW, out);
		last = at;
		n++;
	}
	var here = player_pos(who, t);
	var marker = player_pos(S.by[P.lost], t);
	pen_ring(cam, here, 0.75, PEN_YELLOW, ink, out);
	pen_ring(cam, marker, 0.65, PEN_RED, ink, out);
	var gap = vec3_sub(here, marker);
	for (var g = 0; g < 8; g += 2) {
		var a = vec3_add(marker, vec3_scale(gap, g / 8));
		var b = vec3_add(marker, vec3_scale(gap, (g + 1) / 8));
		emit_line(cam, vec3(a.x, 0.03, a.z), vec3(b.x, 0.03, b.z), 2.5, PEN_WHITE, 0.8 * ink, LAYER_SHADOW, out);
	}
}
function pen_ring(cam, at, radius, colour, alpha, out) {
	for (var k = 0; k < 20; k++) {
		var a = 2 * Math.PI * k / 20;
		var b = 2 * Math.PI * (k + 1) / 20;
		emit_line(cam, vec3(at.x + radius * math_cos(a), 0.03, at.z + radius * math_sin(a)),
			vec3(at.x + radius * math_cos(b), 0.03, at.z + radius * math_sin(b)), 3, colour, alpha, LAYER_SHADOW, out);
	}
}

// Every time in the story after the kick, moved for the ball's slower
// flight: a time in the flight is stretched, a time after it shifted.
function stretched(s) {
	var kick = s.kick_at;
	var goal = s.goal_at;
	var k = s.flight_stretch;
	var warp = function (t) {
		if (t <= kick) return t;
		if (t <= goal) return kick + (t - kick) * k;
		return t + (goal - kick) * (k - 1);
	};
	for (var i = 0; i < s.players.length; i++) {
		var p = s.players[i];
		for (var j = 0; j < p.path.length; j++) p.path[j][0] = warp(p.path[j][0]);
		var d = p.does;
		if (d.shadow) { d.shadow.from = warp(d.shadow.from); d.shadow.to = warp(d.shadow.to); }
		if (d.grabs) { d.grabs.from = warp(d.grabs.from); d.grabs.to = warp(d.grabs.to); }
		if (d.jumps !== undefined) d.jumps = warp(d.jumps);
	}
	for (var e = 0; e < s.pushes.length; e++) s.pushes[e].at = warp(s.pushes[e].at);
	s.keeper_late = s.keeper_late * k;
	s.header_at = warp(s.header_at);
	s.celebrate_at = warp(s.celebrate_at);
	s.lineup.at = warp(s.lineup.at);
	s.loop = warp(s.loop);
	s.goal_at = warp(goal);
}

// ── Paths: where a player is ──

// The point on a path of [seconds, x, z] keys at `t`: a cubic Hermite
// through the keys, its slopes from the neighbours, still at both ends.
function path_at(keys, t) {
	var n = keys.length;
	if (t <= keys[0][0]) return vec3(keys[0][1], 0, keys[0][2]);
	if (t >= keys[n - 1][0]) return vec3(keys[n - 1][1], 0, keys[n - 1][2]);
	var i = 0;
	while (keys[i + 1][0] < t) i++;
	var a = keys[i];
	var b = keys[i + 1];
	var h = b[0] - a[0];
	var u = (t - a[0]) / h;
	var ma = path_slope(keys, i);
	var mb = path_slope(keys, i + 1);
	var h00 = 2 * u * u * u - 3 * u * u + 1;
	var h10 = u * u * u - 2 * u * u + u;
	var h01 = -2 * u * u * u + 3 * u * u;
	var h11 = u * u * u - u * u;
	return vec3(h00 * a[1] + h10 * h * ma.x + h01 * b[1] + h11 * h * mb.x, 0,
		h00 * a[2] + h10 * h * ma.z + h01 * b[2] + h11 * h * mb.z);
}
function path_slope(keys, i) {
	if (i === 0 || i === keys.length - 1) return vec3(0, 0, 0);
	var a = keys[i - 1];
	var b = keys[i + 1];
	var dt = b[0] - a[0];
	return vec3((b[1] - a[1]) / dt, 0, (b[2] - a[2]) / dt);
}

function flat_dir(v, otherwise) {
	var n = Math.sqrt(v.x * v.x + v.z * v.z);
	if (n < 0.000001) return otherwise;
	return vec3(v.x / n, 0, v.z / n);
}

// Where a player stands at `t`, before anyone shoves him: his path, blended
// into a shadow of another player, a taker's set-up at the ball, a dive.
function player_base(p, t) {
	var S = PLAY;
	var at = p.jog && t > p.jog[0][0] ? path_at(p.jog, t) : path_at(p.path, t);
	var sh = p.does.shadow;
	if (sh) {
		var w = (sh.from <= 0 ? 1 : room_smooth((t - sh.from) / 0.4)) * room_smooth((sh.to - t) / 0.5);
		var lag = sh.lag + sh.slips * room_smooth((t - S.kick_at) / (S.header_at - S.kick_at));
		var target = player_base(S.by[sh.who], t - lag);
		at = vec3_lerp(at, vec3(target.x + sh.side[0], 0, target.z + sh.side[1]), w);
	}
	if (p.does.kicks) {
		var set_up = vec3_sub(vec3(S.spot.x, 0, S.spot.z), quat_rotate(KICK_BALL_FROM_ROOT, room_facing_turn(S.chord)));
		at = vec3_lerp(at, set_up, crew_window(t, { from: S.kick_at - 0.6, to: S.kick_at + 0.12, fade_in: 0.45, fade_out: 0.3 }));
	}
	if (p.does.dives) {
		var side = S.aim_at.x < at.x ? -1 : 1;
		var d = room_ease((t - S.dive_at) / DIVE_TIME);
		at = vec3_add(at, vec3(side * 1.9 * d, 0, -0.25 * d));
	}
	return at;
}

// Where a player is at `t`: his base, staggered by the shoves he takes.
function player_pos(p, t) {
	var S = PLAY;
	var at = player_base(p, t);
	for (var i = 0; i < S.pushes.length; i++) {
		var e = S.pushes[i];
		if (e.to !== p.name) continue;
		var since = t - e.at;
		if (since < 0 || since > 1) continue;
		var away = flat_dir(vec3_sub(at, player_base(S.by[e.from], t)), X_AXIS);
		at = vec3_add(at, vec3_scale(away, 0.24 * crew_window(since, { from: 0, to: 0.45, fade_in: 0.12, fade_out: 0.4 })));
	}
	return at;
}

// ── The run: a stride clock, the feet set down on it ──

var GAIT_STEP = 0.02;

// The stride clock: a full stride (two steps) is `gait_stride(speed)`
// metres, so its phase is the distance run over that, summed once from the
// story's start.
function gait_stride(speed) { return 0.9 + 0.28 * speed; }
function gait_table(p) {
	var out = [0];
	var last = player_pos(p, PLAY.start);
	var phase = 0;
	for (var k = 1; PLAY.start + k * GAIT_STEP <= PLAY.loop + GAIT_STEP; k++) {
		var now = player_pos(p, PLAY.start + k * GAIT_STEP);
		var dist = Math.sqrt((now.x - last.x) * (now.x - last.x) + (now.z - last.z) * (now.z - last.z));
		phase += dist / gait_stride(dist / GAIT_STEP);
		out.push(phase);
		last = now;
	}
	return out;
}
function gait_phase(p, t) {
	var at = Math.max(0, t - PLAY.start) / GAIT_STEP;
	var i = Math.min(p.phases.length - 2, Math.floor(at));
	var s = at - i;
	return p.phases[i] + (p.phases[i + 1] - p.phases[i]) * s;
}

// One foot's ankle in the runner's frame. In stance it slides back under
// him at his speed (so it stays put on the grass); in swing it lifts,
// kicks back and comes through. `dir` is his travel in his own frame, so a
// sideways shuffle steps sideways.
function gait_foot(side, phase, sigma, stride, dir, speed) {
	var q = room_cycle(phase + (side === LEFT ? 0 : 0.5), 1);
	var span = stride * sigma;
	var along;
	var lift = 0;
	if (q < sigma) along = span * (0.5 - q / sigma);
	else {
		var k = (q - sigma) / (1 - sigma);
		along = span * (room_smooth(k) - 0.5) - 0.1 * clamp01(speed / 7) * math_sin(Math.PI * k);
		lift = (0.07 + 0.035 * speed) * math_sin(Math.PI * k);
	}
	return vec3(0.1 * side + dir.x * along, 0.09 + lift, dir.z * along);
}

// ── A player's state: where, which way, how fast ──

function player_state(p, t) {
	var S = PLAY;
	var root = player_pos(p, t);
	var vel = vec3_scale(vec3_sub(player_pos(p, t + 0.04), player_pos(p, t - 0.04)), 1 / 0.08);
	var acc = vec3_scale(vec3_add(vec3_sub(player_pos(p, t + 0.12), root), vec3_sub(player_pos(p, t - 0.12), root)), 1 / 0.0144);
	var speed = vec3_length(vel);
	var watch_at = p.does.dives ? Math.min(t, S.dive_at) : t;
	var to_ball = flat_dir(vec3_sub(ball_guess(watch_at), root), Z_AXIS);
	var runs = room_smooth((speed - 1.2) / 2.5);
	if (p.team === "keeper") runs = 0;
	if (p.team === "home" && t > S.celebrate_at) runs = room_smooth((speed - 0.3) / 1);
	var facing = flat_dir(vec3_lerp(to_ball, flat_dir(vel, to_ball), runs), to_ball);
	if (p.does.kicks) {
		var kw = crew_window(t, { from: S.kick_at - 0.6, to: S.kick_at + 0.3, fade_in: 0.3, fade_out: 0.3 });
		facing = flat_dir(vec3_lerp(facing, S.chord, kw), S.chord);
	}
	if (p.does.heads_it) {
		var hw = crew_window(t, { from: S.header_at - 0.6, to: S.header_at + 0.25, fade_in: 0.3, fade_out: 0.3 });
		var to_aim = flat_dir(vec3_sub(S.aim_at, root), Z_AXIS);
		facing = flat_dir(vec3_lerp(facing, to_aim, hw), to_aim);
	}
	if (p.jog_from !== undefined) {
		// In the line he faces the fans, from a little before he is in place
		// until he jogs off.
		var face = vec3(S.lineup.face[0], 0, S.lineup.face[1]);
		var lw = crew_window(t, { from: S.lineup.at - 0.5, to: p.jog_from + 0.35, fade_in: 0.6, fade_out: 0.45 });
		facing = flat_dir(vec3_lerp(facing, face, lw), face);
	}
	var turn = room_facing_turn(facing);
	var unturn = quat_conjugate(turn);
	return {
		root: root, facing: facing, turn: turn, unturn: unturn, speed: speed,
		vl: quat_rotate(vel, unturn), al: quat_rotate(acc, unturn), phase: gait_phase(p, t),
	};
}

// A world point in a player's own frame.
function in_frame(st, world) { return quat_rotate(vec3_sub(world, st.root), st.unturn); }

// ── A player's pose: the run, then each thing the story makes him do ──

// A jump's time in the air: 0.66 s is a take-off of 3.2 m/s, 0.53 m up.
var JUMP_AIR = 0.66;
// A keeper's dive, from his push off to full stretch.
var DIVE_TIME = 0.38;
var KICK_BALL_FROM_ROOT = vec3(-0.1, 0, 0.56);
var KICK_KEYS = [[0, -0.1, 0.09, -0.15], [0.35, -0.08, 0.45, -0.5], [0.615, -0.1, 0.12, 0.38], [0.9, -0.2, 0.62, 0.78], [1, -0.15, 0.3, 0.4]];

function keyed(keys, u) {
	if (u <= keys[0][0]) return vec3(keys[0][1], keys[0][2], keys[0][3]);
	for (var i = 0; i < keys.length - 1; i++) {
		var a = keys[i];
		var b = keys[i + 1];
		if (u <= b[0]) {
			var s = room_smooth((u - a[0]) / (b[0] - a[0]));
			return vec3(a[1] + (b[1] - a[1]) * s, a[2] + (b[2] - a[2]) * s, a[3] + (b[3] - a[3]) * s);
		}
	}
	var z = keys[keys.length - 1];
	return vec3(z[1], z[2], z[3]);
}

function hands_both(f) { return { left: f(LEFT), right: f(RIGHT) }; }
function blend_hands(a, b, w) { return { left: vec3_lerp(a.left, b.left, w), right: vec3_lerp(a.right, b.right, w) }; }

// The pose in the player's frame, +z his front. `ball` is where the ball is,
// for his eyes; null when his eyes don't matter (the header's own sum).
function player_pose(p, t, st, ball, b) {
	var S = PLAY;
	var s = st.speed;
	var run = room_smooth(s / 1.2);
	var fast = clamp01(s / 7.5);
	var dir = flat_dir(st.vl, Z_AXIS);
	var sigma = 0.62 - 0.22 * fast;
	var stride = gait_stride(s);
	var swing = math_cos(2 * Math.PI * st.phase);
	var pose = {
		pelvis: vec3(0, 0.9 - 0.03 * run - (0.012 + 0.025 * fast) * run * math_cos(4 * Math.PI * (st.phase - sigma / 2)), 0),
		stoop: 0.05 + 0.16 * fast + Math.max(-0.1, Math.min(0.12, 0.02 * st.al.z)),
		roll: Math.max(-0.3, Math.min(0.3, -0.035 * st.al.x)),
		twist: 0.2 * run * fast * swing,
		tilt: 0,
		head: { yaw: 0, pitch: 0 },
		feet: { left: vec3(0, 0, 0), right: vec3(0, 0, 0) },
		hands: hands_both(function (side) {
			var sw = side === RIGHT ? swing : -swing;
			var amp = run * (0.06 + 0.24 * fast);
			return vec3(side * (0.22 + 0.03 * run), 0.08 + 0.2 * run * fast + 0.08 * Math.max(0, sw) * run, 0.06 + amp * sw);
		}),
		reach: { left: null, right: null },
		looks: 1,
	};
	var stepping = run;
	var idle_feet = { left: vec3(0.15, 0.09, 0.04), right: vec3(-0.15, 0.09, -0.04) };

	// The keeper's ready crouch, and his dive.
	if (p.team === "keeper") {
		pose.pelvis = vec3_add(pose.pelvis, vec3(0, -0.08, 0));
		pose.stoop += 0.22;
		pose.hands = hands_both(function (side) { return vec3(side * 0.28, 0.25, 0.32); });
		idle_feet = { left: vec3(0.22, 0.09, 0.02), right: vec3(-0.22, 0.09, 0.02) };
	}
	if (p.does.dives) {
		var tau = t - S.dive_at;
		var d = room_ease(tau / DIVE_TIME);
		var toward = in_frame(st, vec3_add(st.root, vec3(S.aim_at.x < st.root.x ? -1 : 1, 0, 0)));
		var sl = toward.x < 0 ? -1 : 1;
		stepping *= 1 - d;
		pose.tilt = -sl * 1.4 * d;
		pose.pelvis = vec3(0, pose.pelvis.y + (0.26 - pose.pelvis.y) * d + (tau > 0 ? 0.45 * math_sin(Math.PI * clamp01(tau / (DIVE_TIME + 0.1))) : 0), 0);
		pose.stoop = pose.stoop * (1 - d);
		pose.hands = blend_hands(pose.hands, hands_both(function (side) { return vec3(sl * 0.1 + side * 0.12, 0.98, 0.12); }), d);
		idle_feet = {
			left: vec3_lerp(idle_feet.left, vec3(0.12, pose.pelvis.y - 0.86, 0.05), d),
			right: vec3_lerp(idle_feet.right, vec3(-0.12, pose.pelvis.y - 0.86, 0.05), d),
		};
	}

	var gait = {
		left: gait_foot(LEFT, st.phase, sigma, stride, dir, s),
		right: gait_foot(RIGHT, st.phase, sigma, stride, dir, s),
	};
	pose.feet = { left: vec3_lerp(idle_feet.left, gait.left, stepping), right: vec3_lerp(idle_feet.right, gait.right, stepping) };

	// The walk-up: the ball in both hands, then bent over to set it down.
	if (p.does.places !== undefined && ball !== null) {
		var hold = crew_window(t, { from: S.start - 1, to: p.does.places + 0.5, fade_in: 0.1, fade_out: 0.25 });
		if (hold > 0) {
			var on = in_frame(st, ball);
			pose.reach.left = { at: vec3_add(on, vec3(0.13, 0, -0.04)), w: hold };
			pose.reach.right = { at: vec3_add(on, vec3(-0.13, 0, -0.04)), w: hold };
		}
		pose.stoop += 0.55 * crew_window(t, { from: p.does.places - 0.15, to: p.does.places + 0.6, fade_in: 0.4, fade_out: 0.35 });
	}

	// The delivery: a plant, a backswing, the strike, the follow-through.
	if (p.does.kicks) {
		var kw = crew_window(t, { from: S.kick_at - 0.45, to: S.kick_at + 0.4, fade_in: 0.12, fade_out: 0.25 });
		var u = (t - (S.kick_at - 0.4)) / 0.65;
		pose.feet = {
			left: vec3_lerp(pose.feet.left, vec3(0.22, 0.09, 0.15), kw),
			right: vec3_lerp(pose.feet.right, keyed(KICK_KEYS, u), kw),
		};
		pose.hands = blend_hands(pose.hands, { left: vec3(0.5, 0.32, 0.15), right: vec3(-0.32, 0.15, -0.2) }, kw);
		pose.stoop -= 0.14 * kw;
		pose.roll -= 0.14 * kw;
	}

	// A jump: a crouch, the take-off, the tuck, the landing. The scorer's
	// is timed so his head is at the top of it at the header.
	var takeoff = p.does.heads_it ? S.header_at - JUMP_AIR / 2 : p.does.jumps;
	if (takeoff !== undefined) {
		var tj = t - takeoff;
		var crouch = crew_window(tj, { from: -0.24, to: 0, fade_in: 0.16, fade_out: 0.08 }) +
			crew_window(tj, { from: JUMP_AIR, to: JUMP_AIR + 0.25, fade_in: 0.05, fade_out: 0.2 });
		var aloft_now = tj > 0 && tj < JUMP_AIR;
		var air = aloft_now ? 4.9 * JUMP_AIR * tj - 4.9 * tj * tj : 0;
		var tuck = aloft_now ? math_sin(Math.PI * tj / JUMP_AIR) : 0;
		var aloft = crew_window(tj, { from: 0, to: JUMP_AIR, fade_in: 0.05, fade_out: 0.05 });
		var near = crew_window(tj, { from: -0.3, to: JUMP_AIR + 0.15, fade_in: 0.12, fade_out: 0.2 });
		pose.pelvis = vec3_add(pose.pelvis, vec3(0, -0.17 * crouch + air, 0));
		pose.stoop += 0.25 * crouch;
		var landing = { left: vec3(0.14, 0.09, 0.1), right: vec3(-0.14, 0.09, -0.05) };
		var flying = {
			left: vec3(0.13, air + 0.12 + 0.2 * tuck, -0.04 - 0.14 * tuck),
			right: vec3(-0.13, air + 0.1 + 0.14 * tuck, 0.04 - 0.08 * tuck),
		};
		pose.feet = blend_hands(blend_hands(pose.feet, landing, 0.8 * near), flying, aloft);
		pose.hands = blend_hands(pose.hands, hands_both(function (side) { return vec3(side * 0.4, 0.5, 0.2); }), near);
		if (p.does.heads_it) {
			var arch = crew_window(t, { from: S.header_at - 0.3, to: S.header_at - 0.03, fade_in: 0.2, fade_out: 0.05 });
			var snap = crew_window(t, { from: S.header_at - 0.03, to: S.header_at + 0.15, fade_in: 0.05, fade_out: 0.25 });
			pose.stoop += -0.3 * arch + 0.38 * snap;
			pose.head = { yaw: 0, pitch: -0.3 * arch + 0.3 * snap };
			pose.looks = 1 - near;
		}
	}

	// A shirt pulled: one hand on the other man's back, leaning on him.
	var g = p.does.grabs;
	if (g) {
		var gw = crew_window(t, { from: g.from, to: g.to, fade_in: 0.25, fade_out: 0.25 });
		var held = in_frame(st, vec3_add(player_pos(S.by[g.who], t), vec3(0, 1.2, 0)));
		var lean = flat_dir(held, Z_AXIS);
		pose.reach.right = { at: vec3_sub(held, vec3_scale(lean, 0.14)), w: gw };
		pose.stoop += 0.08 * gw * lean.z;
		pose.roll -= 0.12 * gw * lean.x;
	}

	// The shoves: the pusher leans in, both hands on; the pushed one rocks
	// away on a torso spring, arms out for balance.
	for (var i = 0; i < S.pushes.length; i++) {
		var e = S.pushes[i];
		var since = t - e.at;
		if (since < -0.3 || since > 1.4) continue;
		if (e.from === p.name) {
			var pw = crew_window(since, { from: -0.15, to: 0.2, fade_in: 0.12, fade_out: 0.25 });
			var at = in_frame(st, vec3_add(player_pos(S.by[e.to], t), vec3(0, 1.15, 0)));
			var into = flat_dir(at, Z_AXIS);
			pose.stoop += 0.2 * pw * into.z;
			pose.roll -= 0.22 * pw * into.x;
			pose.reach.left = { at: vec3_add(at, vec3(0.12, 0, 0)), w: pw };
			pose.reach.right = { at: vec3_add(at, vec3(-0.12, 0, 0)), w: pw };
		}
		if (e.to === p.name && since > 0) {
			var knock = math_exp(-4 * since) * math_sin(9 * since);
			var off = flat_dir(in_frame(st, vec3_add(st.root, vec3_sub(st.root, player_base(S.by[e.from], t)))), Z_AXIS);
			pose.stoop += 0.28 * knock * off.z;
			pose.roll -= 0.28 * knock * off.x;
			var flail = 0.18 * Math.abs(knock);
			pose.hands = { left: vec3_add(pose.hands.left, vec3(flail, flail, 0)), right: vec3_add(pose.hands.right, vec3(-flail, flail, 0)) };
		}
	}

	// After the goal: the scorer's aeroplane, his team's fists up, the
	// defence's hands on hips and heads down.
	var after = room_smooth((t - S.celebrate_at) / 0.4);
	if (p.team === "home" && after > 0) {
		if (p === S.scorer) {
			pose.hands = blend_hands(pose.hands, hands_both(function (side) { return vec3(side * 0.8, 0.42, -0.05); }), after);
			pose.roll += 0.22 * after * math_sin(1.4 * (t - S.celebrate_at));
			pose.head = { yaw: 0, pitch: -0.25 * after };
			pose.looks = 1 - after;
		} else {
			var up = crew_window(t, { from: S.celebrate_at, to: S.celebrate_at + 3, fade_in: 0.3, fade_out: 0.6 });
			pose.hands = blend_hands(pose.hands, hands_both(function (side) {
				return vec3(side * 0.2, 0.95 + 0.08 * math_sin(9 * t + p.index + side), 0.12);
			}), up);
		}
	}
	var sad = room_smooth((t - S.goal_at - 0.5) / 0.8);
	if (p.team === "away" && sad > 0) {
		pose.hands = blend_hands(pose.hands, hands_both(function (side) { return vec3(side * 0.21, 0.04, 0.03); }), sad);
		pose.stoop += 0.08 * sad;
		pose.looks *= 1 - sad;
		pose.head = { yaw: pose.head.yaw, pitch: pose.head.pitch + 0.45 * sad };
	}

	// The disbelief beat, on the story's clock `b` (the players' clock stands
	// still through it): hands up for the scorer's side, hands on heads for
	// the others, the body frozen as it was.
	var story_t = b === undefined ? t : b;
	var stun = crew_window(story_t, { from: S.goal_at + S.disbelief.freeze, to: S.goal_at + S.hold + 0.6, fade_in: 0.15, fade_out: 0.5 });
	if (stun > 0) {
		var ours = p.team === "home";
		pose.hands = blend_hands(pose.hands, hands_both(function (side) {
			return ours ? vec3(side * 0.34, 1.0, 0.1) : vec3(side * 0.15, 0.78, 0.04);
		}), stun);
	}

	// The eyes on the ball, the head turned and tipped on the torso.
	if (ball !== null && pose.looks > 0) {
		var seen = in_frame(st, ball);
		var from = vec3(seen.x, seen.y - (pose.pelvis.y + 0.75), seen.z);
		var yaw = Math.max(-1.2, Math.min(1.2, math_atan2(from.x, from.z)));
		var pitch = Math.max(-0.9, Math.min(0.6, -math_atan2(from.y, Math.sqrt(from.x * from.x + from.z * from.z)) - pose.stoop));
		pose.head = {
			yaw: pose.head.yaw + (yaw - pose.head.yaw) * pose.looks,
			pitch: pose.head.pitch + (pitch - pose.head.pitch) * pose.looks,
		};
	}
	return pose;
}

// ── The human rig: WorkRobot's skeleton at human proportions ──

var HUMAN_NECK_TOP = vec3(0, 0.6, 0);
var HUMAN_HEAD_MID = vec3(0, 0.12, 0.012);
var HUMAN_ARM_BONE = 0.29;
var HUMAN_LEG_BONE = 0.465;
var QI = quat_identity();

function human_torso_turn(pose) {
	return quat_mul(quat_mul(quat_from_axis_angle(Z_AXIS, pose.roll), quat_from_axis_angle(X_AXIS, pose.stoop)), quat_from_yaw(pose.twist));
}
function human_hips_turn(pose) { return quat_mul(quat_from_axis_angle(Z_AXIS, pose.roll), quat_from_yaw(-0.4 * pose.twist)); }
function human_head_turn(pose) {
	var look = quat_mul(quat_from_yaw(pose.head.yaw - pose.twist), quat_from_axis_angle(X_AXIS, pose.head.pitch));
	return quat_mul(human_torso_turn(pose), look);
}
function human_on_torso(pose, local) { return vec3_add(pose.pelvis, quat_rotate(local, human_torso_turn(pose))); }
function human_neck(pose) { return human_on_torso(pose, HUMAN_NECK_TOP); }
function human_head_mid(pose) { return vec3_add(human_neck(pose), quat_rotate(HUMAN_HEAD_MID, human_head_turn(pose))); }
function human_hand(pose, side) {
	var held = human_on_torso(pose, side === LEFT ? pose.hands.left : pose.hands.right);
	var reach = side === LEFT ? pose.reach.left : pose.reach.right;
	return reach === null ? held : vec3_lerp(held, reach.at, reach.w);
}

// Turns draws by `q` about `pivot`: the keeper's whole body in his dive.
function room_turned_about(pivot, q, draws) {
	var out = [];
	for (var i = 0; i < draws.length; i++) {
		var d = draws[i];
		out.push(draw_moved(d, vec3_add(pivot, quat_rotate(vec3_sub(d.pos, pivot), q)), d.scale, quat_mul(q, d.rot)));
	}
	return out;
}
function tilted(pose, local) {
	if (pose.tilt === 0) return local;
	return vec3_add(pose.pelvis, quat_rotate(vec3_sub(local, pose.pelvis), quat_from_axis_angle(Z_AXIS, pose.tilt)));
}

var BOOT = rgb(0.03, 0.03, 0.03);
// A colour given as the hex it should show on the screen where a face is
// lit at 1: `tone`'s curve undone, channel by channel.
function on_screen(hex) {
	var lin = function (v) { return -math_log(1 - math_pow(v / 255, 2.2)) / EXPOSURE; };
	return rgb(lin((hex >> 16) & 255), lin((hex >> 8) & 255), lin(hex & 255));
}
// ROC, the scoring side, wear the Roc logo's purple: 0x612BDE, `logo_dark`
// in roc-apps/canvas_apps/safari/BirdStills.roc (the logo's two purples;
// the light one, 0x8257E5, is their fans' second colour). CPP wear red.
var ROC_HEX = 0x612BDE;
var ROC_LIGHT_HEX = 0x8257E5;
var ROC_PURPLE = on_screen(ROC_HEX);
var ROC_LIGHT = on_screen(ROC_LIGHT_HEX);
var CPP_RED = rgb(0.55, 0.03, 0.03);
var KITS = {
	home: { shirt: ROC_PURPLE, shorts: rgb(0.8, 0.8, 0.78), socks: ROC_PURPLE, gloves: null },
	away: { shirt: CPP_RED, shorts: rgb(0.03, 0.03, 0.04), socks: CPP_RED, gloves: null },
	keeper: { shirt: rgb(0.5, 0.68, 0.03), shorts: rgb(0.04, 0.04, 0.04), socks: rgb(0.5, 0.68, 0.03), gloves: rgb(0.85, 0.85, 0.85) },
};
var SKINS = [rgb(0.62, 0.42, 0.3), rgb(0.4, 0.25, 0.15), rgb(0.22, 0.13, 0.08), rgb(0.7, 0.5, 0.38), rgb(0.5, 0.33, 0.21)];

function human_arm(kit, skin, from, to, side) {
	var limb = robot_bend(from, to, HUMAN_ARM_BONE, vec3(0.5 * side, -0.3, -1));
	var elbow = limb.joint;
	var wrist = limb.end;
	var sleeve = vec3_lerp(from, elbow, 0.5);
	var toward = vec3_normalize(vec3_sub(wrist, elbow));
	var hand = kit.gloves === null ? skin : kit.gloves;
	return [
		room_piece(SPHERE, from, vec3(0.12, 0.12, 0.12), QI, kit.shirt),
		room_rod(LIMB, from, sleeve, 0.105, kit.shirt),
		room_rod(LIMB, sleeve, elbow, 0.075, skin),
		room_rod(LIMB, elbow, wrist, 0.065, skin),
		room_piece(CUBE, vec3_add(wrist, vec3_scale(toward, 0.05)), kit.gloves === null ? vec3(0.06, 0.1, 0.04) : vec3(0.1, 0.13, 0.06), quat_between(UP_AXIS, toward), hand),
	];
}
function human_leg(kit, skin, from, to, side) {
	var limb = robot_bend(from, to, HUMAN_LEG_BONE, vec3(0.1 * side, 0, 1));
	var knee = limb.joint;
	var ankle = limb.end;
	var hem = vec3_lerp(from, knee, 0.4);
	var sock = vec3_lerp(knee, ankle, 0.2);
	var shin = vec3_normalize(vec3_sub(ankle, knee));
	var toe = vec3_normalize(vec3_sub(Z_AXIS, vec3_scale(shin, vec3_dot(shin, Z_AXIS))));
	return [
		room_rod(LIMB, from, hem, 0.17, kit.shorts),
		room_rod(LIMB, hem, knee, 0.125, skin),
		room_rod(LIMB, knee, sock, 0.095, skin),
		room_rod(LIMB, sock, ankle, 0.095, kit.socks),
		room_piece(SPHERE, vec3_add(ankle, vec3_add(vec3_scale(toe, 0.06), vec3_scale(shin, 0.03))), vec3(0.1, 0.09, 0.27), quat_between(Z_AXIS, toe), BOOT),
	];
}

// A player built in `pose`, in his own frame: shorts, a shirt over a waist
// and chest, a neck, a round head (no face, no hair), arms and legs. With
// `hair` (a colour), a few faces more on the head: a cap of hair over its
// top and back, and a beard round the jaw and chin.
function human_parts(kit, skin, pose, hair) {
	var head = [room_piece(HEAD_SHAPE, HUMAN_HEAD_MID, vec3(0.2, 0.245, 0.225), QI, skin)];
	if (hair) {
		head.push(room_piece(SPHERE, vec3_add(HUMAN_HEAD_MID, vec3(0, 0.06, -0.018)), vec3(0.218, 0.17, 0.238), QI, hair));
		head.push(room_piece(SPHERE, vec3_add(HUMAN_HEAD_MID, vec3(0, -0.072, 0.038)), vec3(0.172, 0.14, 0.17), QI, hair));
	}
	var torso = human_torso_turn(pose);
	var hips = human_hips_turn(pose);
	var hip = function (side) { return vec3_add(pose.pelvis, quat_rotate(vec3(0.095 * side, -0.05, 0), hips)); };
	var shoulder = function (side) { return human_on_torso(pose, vec3(0.2 * side, 0.47, 0)); };
	return join([
		room_placed(pose.pelvis, hips, [room_piece(SPHERE, vec3(0, 0, 0), vec3(0.33, 0.24, 0.23), QI, kit.shorts)]),
		room_placed(pose.pelvis, torso, [
			room_piece(SPHERE, vec3(0, 0.17, 0), vec3(0.3, 0.24, 0.2), QI, kit.shirt),
			room_piece(SPHERE, vec3(0, 0.37, 0.005), vec3(0.4, 0.32, 0.25), QI, kit.shirt),
			room_piece(SPHERE, vec3(0, 0.48, -0.01), vec3(0.45, 0.13, 0.21), QI, kit.shirt),
			room_piece(LIMB, vec3(0, 0.575, 0), vec3(0.09, 0.1, 0.09), QI, skin),
		]),
		room_placed(human_neck(pose), human_head_turn(pose), head),
		human_arm(kit, skin, shoulder(LEFT), human_hand(pose, LEFT), LEFT),
		human_arm(kit, skin, shoulder(RIGHT), human_hand(pose, RIGHT), RIGHT),
		human_leg(kit, skin, hip(LEFT), pose.feet.left, LEFT),
		human_leg(kit, skin, hip(RIGHT), pose.feet.right, RIGHT),
	]);
}

function player_draws(p, st, pose) {
	var looks = p.does.looks;
	var skin = looks ? rgb(looks.skin[0], looks.skin[1], looks.skin[2]) : SKINS[Math.floor(hash01(p.index + 40) * SKINS.length)];
	var draws = human_parts(KITS[p.team], skin, pose, looks ? rgb(looks.hair[0], looks.hair[1], looks.hair[2]) : null);
	if (pose.tilt !== 0) draws = room_turned_about(pose.pelvis, quat_from_axis_angle(Z_AXIS, pose.tilt), draws);
	return room_placed(st.root, st.turn, draws);
}

// Where the ball meets the scorer's forehead: his head's middle at the
// header, and a ball's width ahead of it along his gaze.
function header_contact() {
	var S = PLAY;
	var st = player_state(S.scorer, S.header_at);
	var pose = player_pose(S.scorer, S.header_at, st, null);
	var mid = tilted(pose, human_head_mid(pose));
	var gaze = quat_rotate(Z_AXIS, human_head_turn(pose));
	var local = vec3_add(mid, vec3_scale(gaze, 0.11 + BALL_SIZE / 2));
	return vec3_add(st.root, quat_rotate(local, st.turn));
}

// ── The ball ──

// Where the players think the ball is (for which way they face), with no
// need of the header's sum: the ball's chord, not its curve.
function ball_guess(t) {
	var S = PLAY;
	if (t <= S.kick_at) return S.spot;
	if (t <= S.header_at) return vec3_lerp(S.spot, S.guess_contact, (t - S.kick_at) / (S.header_at - S.kick_at));
	return vec3_lerp(S.guess_contact, S.aim_at, clamp01((t - S.header_at) / (S.goal_at - S.header_at)));
}

// Before the kick: carried in front of the taker at his chest, set down on
// the arc at his `places` time, and there until he kicks it.
function ball_walked_up(t) {
	var S = PLAY;
	var down = S.taker.does.places;
	if (t >= down + 0.55) return S.spot;
	var root = player_pos(S.taker, Math.min(t, down));
	var ahead = flat_dir(vec3_sub(S.spot, root), X_AXIS);
	var held = vec3(root.x + 0.4 * ahead.x, 1.02, root.z + 0.4 * ahead.z);
	return vec3_lerp(held, S.spot, room_smooth((t - down) / 0.55));
}

// The ball: still at the corner arc, then the delivery (a parabola over
// the chord, slowed by drag so it drops late, curling in toward the goal),
// off the forehead into the net, caught by it and dropping to the grass.
function ball_at(t) {
	var S = PLAY;
	if (t <= S.kick_at) return ball_walked_up(t);
	var hit = S.contact;
	if (t <= S.header_at) {
		var u = (t - S.kick_at) / (S.header_at - S.kick_at);
		var k = S.ball.drag;
		var s = (1 - math_exp(-k * u)) / (1 - math_exp(-k));
		var chord = vec3_sub(hit, S.spot);
		var inward = flat_dir(vec3(-chord.z, 0, chord.x), Z_AXIS);
		return vec3_add(vec3_add(S.spot, vec3_scale(chord, s)),
			vec3_add(vec3_scale(inward, S.ball.curl * math_sin(Math.PI * s)), vec3(0, S.ball.peak * 4 * s * (1 - s), 0)));
	}
	if (t <= S.goal_at) {
		var v = (t - S.header_at) / (S.goal_at - S.header_at);
		return vec3_add(vec3_lerp(hit, S.aim_at, v), vec3(0, -0.12 * 4 * v * (1 - v), 0));
	}
	var tau = t - S.goal_at;
	var on = flat_dir(vec3_sub(S.aim_at, hit), vec3(0, 0, -1));
	var travel = 1.3 * (1 - math_exp(-7 * tau));
	var fall = (S.aim_at.y - hit.y) / (S.goal_at - S.header_at);
	var y = Math.max(BALL_SIZE / 2, S.aim_at.y + fall * 0.14 * (1 - math_exp(-7 * tau)) - 4.9 * tau * tau);
	var at = vec3_add(S.aim_at, vec3_scale(on, travel));
	return vec3(at.x, y, Math.max(-1.85, at.z));
}

// ── The cameras ──

// A camera at `eye` looking at `aim`, its vertical field `fov` radians.
function look(eye, aim, fov, width, height) {
	var forward = vec3_normalize(vec3_sub(aim, eye));
	var right = vec3_normalize(vec3_cross(forward, UP_AXIS));
	var up = vec3_cross(right, forward);
	return { eye: eye, forward: forward, right: right, up: up, width: width, height: height, focal: 0.5 * height / math_tan(fov / 2) };
}

// The live director, from behind the taker: first tight on the jostling in
// the box, then out to a wide shot of the taker and the goal, held for the
// whole kick; at the celebration it eases onto the scorer.
var LIVE_EYE = vec3(44, 4.2, -1.6);
var TIGHT_AIM = vec3(-0.5, 1.1, 7.5);
var TIGHT_FIELD = 0.13;
var WIDE_AIM = vec3(17, 0.2, 5.2);
var WIDE_FIELD = 0.66;
var FOLLOW_TIGHT = 0.15;

function camera_at(t, width, height) {
	var S = PLAY;
	if (t >= S.crowd_at) return crowd_camera_at(t, width, height);
	var shot = S.director[0];
	for (var i = 1; i < S.director.length; i++) if (t >= S.director[i][0]) shot = S.director[i];
	var into = t - shot[0];
	if (shot[1] === "taker") {
		// Close on the taker as he walks the ball to the flag, from low by
		// the boards behind him, easing after him.
		var him = player_pos(S.taker, t - 0.25);
		return look(vec3(42.5, 2.0, -3.2), vec3(him.x, 0.95, him.z), 0.3 - 0.06 * room_smooth(into / 3), width, height);
	}
	if (shot[1] === "box") {
		// Tight on the box, drifting slowly across the jostling.
		return look(LIVE_EYE, vec3_add(TIGHT_AIM, vec3(0.9 - 0.9 * room_smooth(into / 2.2), 0, 0)), TIGHT_FIELD, width, height);
	}
	if (shot[1] === "taker_close") {
		// Over his shoulder as he waits, the box packed beyond him.
		var at = player_pos(S.taker, t);
		return look(vec3(at.x + 3.4, 2.0, at.z + 0.45 - 0.15 * into), vec3(at.x - 9, 1.1, at.z + 0.9), 0.36, width, height);
	}
	// The wide: it settles from a little tighter on the taker as he runs.
	var out = room_ease(into / 1.1);
	var aim = vec3_lerp(vec3(29, 0.6, 3.6), WIDE_AIM, out);
	var fov = 0.46 + (WIDE_FIELD - 0.46) * out;
	// From the kick the camera follows the ball through its flight (a short
	// average of where it has just been, so the pan is smooth), leaning
	// toward the goal mouth as it goes, and zooms in as the ball nears the
	// box: tightest at the header, held so the ball is big going in.
	if (t > S.kick_at) {
		var chase = vec3(0, 0, 0);
		for (var k = 0; k < 5; k++) chase = vec3_add(chase, vec3_scale(ball_at(Math.min(t, S.goal_at + 0.3) - 0.07 * k), 0.2));
		var flight = clamp01((t - S.kick_at) / (S.header_at - S.kick_at));
		var zoom = room_ease(flight);
		var mouth = vec3_lerp(S.contact, S.aim_at, 0.45);
		var target = vec3_lerp(chase, mouth, 0.45 * zoom);
		target = vec3(target.x, 0.5 * target.y + 0.45, target.z);
		var follow = room_smooth((t - S.kick_at) / 0.35);
		aim = vec3_lerp(aim, target, follow);
		fov = fov + (FOLLOW_TIGHT - fov) * zoom * follow;
	}
	var eye = LIVE_EYE;
	var party = room_ease((t - S.celebrate_at) / 1.8);
	if (party > 0) {
		var scorer = player_pos(S.scorer, t - 0.3);
		var at = vec3(scorer.x, 1, scorer.z);
		aim = vec3_lerp(aim, at, party);
		eye = vec3_lerp(eye, vec3_add(at, vec3(14, 5, -4)), 0.6 * party);
		fov = fov + (0.45 - fov) * party;
	}
	if (t >= S.lineup.at - S.lineup.cut_before) return front_camera_at(t, width, height);
	return look(eye, aim, fov, width, height);
}

// The fans: after GOAL has gone and the picture has breathed, a cut to the
// end stand behind the corner from out on the pitch, the red fans still
// jumping and their flags up, the scorers jogging back toward the camera
// below them, the camera creeping along the tiers.
function crowd_camera_at(t, width, height) {
	var S = PLAY;
	var into = t - S.crowd_at;
	var drift = room_smooth(into / S.announce.crowd);
	return look(vec3(34 - 3 * drift, 5.5, 26), vec3(12 - 3 * drift, 2.6, 0), 0.6, width, height);
}

// The cut to the line-up: a camera low by the boards behind the goal line,
// in front of the fans, so the line faces it. It drifts in as the line
// forms, and once the players jog off it rises a little and follows them.
function front_camera_at(t, width, height) {
	var S = PLAY;
	var L = S.lineup;
	var middle = L.x + L.gap * (L.order.length - 1) / 2;
	var settle = room_ease((t - (L.at - L.cut_before)) / (L.cut_before + 0.6));
	var eye = vec3(middle + 7.6 - 0.8 * settle, 2.4, -3.9 + 0.3 * settle);
	var aim = vec3(middle - 0.6, 1.0, L.z + 1.2);
	var away = room_ease((t - S.banner_at) / 3.5);
	if (away > 0) {
		var lead = player_pos(S.scorer, t);
		aim = vec3_lerp(aim, vec3(lead.x - 2, 0.9, lead.z), away);
		eye = vec3_add(eye, vec3(0, 2.4 * away, 0));
	}
	return look(eye, aim, 0.56 + 0.04 * away, width, height);
}

// The first replay, from the far side of the box, high enough to hold every
// player for the whole kick: the ball comes from the flag toward us.
var FAR_EYE = vec3(-25, 12, 13);
var FAR_AIM = vec3(8, -1.2, 4.5);
function far_side_camera_at(t, width, height) {
	var S = PLAY;
	var u = room_smooth((t - S.replay.from) / (S.replay.to - S.replay.from));
	var aim = vec3_lerp(FAR_AIM, vec3(1, 0.6, 6), u);
	return look(vec3_add(FAR_EYE, vec3(0, -1.2 * u, -1.5 * u)), aim, 0.62, width, height);
}

// The second replay: low behind the net, a little off the far post,
// drifting across as it watches between the scorer's head and the ball.
var NET_EYE = vec3(-2.6, 2.1, -5.8);
function behind_net_camera_at(t, width, height) {
	var S = PLAY;
	var u = room_smooth((t - S.replay.from) / (S.replay.to - S.replay.from));
	var eye = vec3_add(NET_EYE, vec3(2.2 * u, 0.3 * u, 0));
	var aim = vec3_lerp(S.contact, ball_at(t), 0.4 * room_smooth((t - S.kick_at) / 0.6));
	return look(eye, vec3(aim.x, 0.6 * aim.y + 0.5, aim.z), 0.5, width, height);
}

// ── The pitch: stripes, lines, the goal and its net, the flag, the boards ──

var GRASS_A = rgb(0.07, 0.2, 0.045);
var GRASS_B = rgb(0.09, 0.24, 0.055);
var RUN_OFF = rgb(0.065, 0.17, 0.045);
var CHALK = rgb(0.75, 0.75, 0.72);

function flat_quad(cam, x0, z0, x1, z1, y, tint, layer, out) {
	var world = [x0, y, z0, x1, y, z0, x1, y, z1, x0, y, z1];
	emit_polygon(cam, world, shade(tint, BLACK, UP_AXIS, vec3((x0 + x1) / 2, y, (z0 + z1) / 2), LIGHT, cam.eye), 1, 0, layer, out);
}

// The grass: mown stripes across the pitch, a duller run-off round it.
function pitch_ground(cam, out) {
	var xs = [-40, -34, -17, 0, 17, 34, 60, 300];
	var zs = [-7, 0];
	for (var z = 5.5; z < 61; z += 5.5) zs.push(z);
	zs.push(110, 300);
	// Behind the goal line past the end stand, where the camera looks down.
	flat_quad(cam, 28, -300, 300, -7, 0, RUN_OFF, LAYER_GROUND, out);
	for (var i = 0; i < xs.length - 1; i++) {
		for (var j = 0; j < zs.length - 1; j++) {
			var inside = xs[i] >= -34 && xs[i + 1] <= 34 && zs[j] >= 0;
			var tint = inside ? (j % 2 === 0 ? GRASS_A : GRASS_B) : RUN_OFF;
			flat_quad(cam, xs[i], zs[j], xs[i + 1], zs[j + 1], 0, tint, LAYER_GROUND, out);
		}
	}
}

function chalk_line(cam, ax, az, bx, bz, out) {
	var dx = bx - ax;
	var dz = bz - az;
	var n = Math.sqrt(dx * dx + dz * dz);
	var px = -dz / n * 0.06;
	var pz = dx / n * 0.06;
	var world = [ax + px, 0.01, az + pz, bx + px, 0.01, bz + pz, bx - px, 0.01, bz - pz, ax - px, 0.01, az - pz];
	emit_polygon(cam, world, shade(CHALK, BLACK, UP_AXIS, vec3(ax, 0, az), LIGHT, cam.eye), 1, 0, LAYER_LINES, out);
}
function chalk_arc(cam, cx, cz, r, from, to, pieces, out) {
	for (var i = 0; i < pieces; i++) {
		var a = from + (to - from) * i / pieces;
		var b = from + (to - from) * (i + 1) / pieces;
		chalk_line(cam, cx + r * math_cos(a), cz + r * math_sin(a), cx + r * math_cos(b), cz + r * math_sin(b), out);
	}
}

// The goal line and touchline, the penalty area, the six-yard box, the
// spot, the arc and the corner's quarter circle.
function pitch_lines(cam, out) {
	chalk_line(cam, -34, 0, 34, 0, out);
	chalk_line(cam, 34, 0, 34, 60, out);
	chalk_line(cam, -34, 0, -34, 60, out);
	var boxes = [[20.16, 16.5], [9.16, 5.5]];
	for (var i = 0; i < boxes.length; i++) {
		var w = boxes[i][0];
		var d = boxes[i][1];
		chalk_line(cam, -w, 0, -w, d, out);
		chalk_line(cam, -w, d, w, d, out);
		chalk_line(cam, w, d, w, 0, out);
	}
	flat_quad(cam, -0.13, 10.87, 0.13, 11.13, 0.01, CHALK, LAYER_LINES, out);
	chalk_arc(cam, 0, 11, 9.15, 0.6435, 3.1416 - 0.6435, 10, out);
	chalk_arc(cam, 34, 0, 1, Math.PI / 2, Math.PI, 5, out);
}

var POST_WHITE = rgb(0.85, 0.85, 0.85);
var NET_GREY = rgb(0.45, 0.45, 0.45);
var BOARD_COLOURS = [rgb(0.7, 0.55, 0.03), rgb(0.03, 0.12, 0.35), rgb(0.6, 0.05, 0.05), rgb(0.8, 0.8, 0.8), rgb(0.05, 0.35, 0.15)];

// The things that never move: the goal's frame, the flag's pole, the boards.
function still_draws() {
	var out = [];
	for (var side = -1; side <= 1; side += 2) {
		var x = side * GOAL_HALF;
		out.push(room_rod(CYLINDER, vec3(x, 0, 0), vec3(x, GOAL_HIGH + 0.06, 0), 0.12, POST_WHITE));
		out.push(room_rod(LIMB, vec3(x, GOAL_HIGH, -0.05), vec3(x, 2.25, -1.0), 0.04, NET_GREY));
		out.push(room_rod(LIMB, vec3(x, 2.25, -1.0), vec3(x, 0, -2.0), 0.04, NET_GREY));
	}
	out.push(room_rod(CYLINDER, vec3(-GOAL_HALF - 0.06, GOAL_HIGH, 0), vec3(GOAL_HALF + 0.06, GOAL_HIGH, 0), 0.12, POST_WHITE));
	out.push(room_rod(LIMB, vec3(-GOAL_HALF, 0.02, -2.0), vec3(GOAL_HALF, 0.02, -2.0), 0.04, NET_GREY));
	out.push(room_rod(LIMB, vec3(34, 0, 0), vec3(34, 1.5, 0), 0.04, rgb(0.8, 0.7, 0.05)));
	for (var b = 0; b < 9; b++) {
		var x0 = -36 + 8 * b;
		out.push(room_block(vec3(x0 + 4, 0.45, -4.5), vec3(7.9, 0.9, 0.12), BOARD_COLOURS[b % BOARD_COLOURS.length]));
	}
	for (var c = 0; c < 6; c++) {
		out.push(room_block(vec3(-37.5, 0.45, 2 + 8 * c), vec3(0.12, 0.9, 7.9), BOARD_COLOURS[(c + 2) % BOARD_COLOURS.length]));
	}
	return out;
}

// The corner flag, waving.
function emit_flag(cam, t, out) {
	var wave = 0.12 * math_sin(5 * t);
	var world = [34, 1.5, 0, 34, 1.18, 0, 34 - 0.36, 1.32 + 0.03 * wave, 0.14 + wave];
	emit_polygon(cam, world, shade(rgb(0.85, 0.15, 0.05), BLACK, UP_AXIS, vec3(34, 1.3, 0), LIGHT, cam.eye), 1, 0, LAYER_SCENE, out);
}

// A thin line between two world points, `px` pixels wide on the screen.
function emit_line(cam, a, b, px, colour, alpha, layer, out) {
	var va = camera_view(cam, a);
	var vb = camera_view(cam, b);
	if (va.z < NEAR || vb.z < NEAR) return;
	var ax = cam.width / 2 + va.x * cam.focal / va.z;
	var ay = cam.height / 2 - va.y * cam.focal / va.z;
	var bx = cam.width / 2 + vb.x * cam.focal / vb.z;
	var by = cam.height / 2 - vb.y * cam.focal / vb.z;
	var dx = bx - ax;
	var dy = by - ay;
	var n = Math.sqrt(dx * dx + dy * dy);
	if (n < 0.01) return;
	var nx = -dy / n * px / 2;
	var ny = dx / n * px / 2;
	if (Math.max(ax, bx) < 0 || Math.min(ax, bx) > cam.width || Math.max(ay, by) < 0 || Math.min(ay, by) > cam.height) return;
	out.push({ pts: [ax + nx, ay + ny, bx + nx, by + ny, bx - nx, by - ny, ax - nx, ay - ny],
		r: tone(colour.r), g: tone(colour.g), b: tone(colour.b), a: alpha, add: 0, layer: layer, depth: (va.z + vb.z) / 2 });
}

// The net's profile from the crossbar (v = 0) over the top and down the
// back to the grass (v = 1), at `u` across the goal, bulged where the
// ball has struck it.
function net_point(u, v, ball, bulge) {
	var x = -GOAL_HALF + 2 * GOAL_HALF * u;
	var y;
	var z;
	if (v < 0.35) { var a = v / 0.35; y = GOAL_HIGH + (2.25 - GOAL_HIGH) * a; z = -1.0 * a; }
	else { var b = (v - 0.35) / 0.65; y = 2.25 * (1 - b); z = -1.0 - b; }
	if (bulge > 0 && v > 0.3) {
		var d = Math.sqrt((x - ball.x) * (x - ball.x) + (y - ball.y) * (y - ball.y));
		if (d < 1.4) { var k = 1 - (d / 1.4) * (d / 1.4); z -= bulge * k * k; }
	}
	return vec3(x, y, z);
}

var NET_ACROSS = 12;
var NET_DOWN = 6;
var NET_WHITE = rgb(0.8, 0.8, 0.8);

function emit_net(cam, t, ball, out) {
	var S = PLAY;
	var bulge = 0.4 * crew_window(t, { from: S.goal_at + 0.05, to: S.goal_at + 0.7, fade_in: 0.12, fade_out: 0.7 });
	var grid = [];
	for (var i = 0; i <= NET_ACROSS; i++) {
		var row = [];
		for (var j = 0; j <= NET_DOWN; j++) row.push(net_point(i / NET_ACROSS, j / NET_DOWN, ball, bulge));
		grid.push(row);
	}
	for (var i2 = 0; i2 <= NET_ACROSS; i2++) {
		for (var j2 = 0; j2 <= NET_DOWN; j2++) {
			if (i2 < NET_ACROSS) emit_line(cam, grid[i2][j2], grid[i2 + 1][j2], 1.1, NET_WHITE, 0.6, LAYER_SCENE, out);
			if (j2 < NET_DOWN) emit_line(cam, grid[i2][j2], grid[i2][j2 + 1], 1.1, NET_WHITE, 0.6, LAYER_SCENE, out);
		}
	}
	// The side nets: uprights back from the post, rows out to the profile.
	for (var side = -1; side <= 1; side += 2) {
		var x = side * GOAL_HALF;
		for (var k = 1; k <= 3; k++) {
			var z = -0.5 * k;
			var top = z >= -1 ? GOAL_HIGH + (2.25 - GOAL_HIGH) * -z : 2.25 * (z + 2);
			emit_line(cam, vec3(x, 0, z), vec3(x, top, z), 1.1, NET_WHITE, 0.6, LAYER_SCENE, out);
			var y = 0.6 * k;
			emit_line(cam, vec3(x, y, 0), vec3(x, y, -2 + y / 2.25), 1.1, NET_WHITE, 0.6, LAYER_SCENE, out);
		}
	}
}

// A soft dark blob on the grass under a body at `height`, cast a little
// away from the sun.
function emit_blob(cam, at, height, radius, out) {
	var lift = Math.max(0, height);
	var cx = at.x - SUN_DIR.x / SUN_DIR.y * 0.5 * lift;
	var cz = at.z - SUN_DIR.z / SUN_DIR.y * 0.5 * lift;
	var r = radius * (1 + 0.15 * lift);
	var world = [];
	for (var k = 0; k < 10; k++) {
		var a = 2 * Math.PI * k / 10;
		world.push(cx + r * math_cos(a), 0.015, cz + 0.8 * r * math_sin(a));
	}
	var dark = rgb(0, 0, 0);
	emit_polygon(cam, world, dark, Math.max(0.05, 0.32 - 0.12 * lift), 0, LAYER_SHADOW, out);
}

// ── The stadium: two stands of tiers and a crowd, kept simple ──

var CONCRETE = rgb(0.32, 0.32, 0.34);
var CONCRETE_TOP = rgb(0.4, 0.4, 0.41);
var ROOF = rgb(0.12, 0.13, 0.15);
// The crowd's colours; the first two and the seventh are ROC's fans, who
// jump after the goal; the last is CPP's.
var CROWD_COLOURS = [ROC_PURPLE, ROC_LIGHT, rgb(0.7, 0.7, 0.7), rgb(0.08, 0.08, 0.1), rgb(0.5, 0.36, 0.25), rgb(0.3, 0.2, 0.12), ROC_PURPLE, rgb(0.5, 0.04, 0.04)];
var ROC_FANS = [true, true, false, false, false, false, true, false];
var TIERS = 9;

function stand_point(o, along, out_dir, a, f, y) {
	return [o.x + along.x * a + out_dir.x * f, y, o.z + along.z * a + out_dir.z * f];
}
function emit_face(cam, pts, tint, n, layer, out) {
	var world = join(pts);
	var mid = vec3((pts[0][0] + pts[2][0]) / 2, (pts[0][1] + pts[2][1]) / 2, (pts[0][2] + pts[2][2]) / 2);
	emit_polygon(cam, world, shade(tint, BLACK, n, mid, LIGHT, cam.eye), 1, 0, layer, out);
}

// A stand starting at `o`, `length` metres along `along`, rising away
// from the pitch along `out_dir`: a riser and a tread a tier, a person-ish
// block of crowd on each tread every 1.5 m, a back wall and a roof. After
// the goal the red fans jump.
function emit_stand(cam, t, o, along, out_dir, length, seed, out) {
	var S = PLAY;
	var facing = vec3_scale(out_dir, -1);
	var piece = 10;
	for (var a = 0; a < length; a += piece) {
		var b = Math.min(length, a + piece);
		for (var k = 0; k < TIERS; k++) {
			var y0 = k === 0 ? 0 : 1.3 + 0.7 * (k - 1);
			var y1 = 1.3 + 0.7 * k;
			emit_face(cam, [stand_point(o, along, out_dir, a, k, y0), stand_point(o, along, out_dir, b, k, y0),
				stand_point(o, along, out_dir, b, k, y1), stand_point(o, along, out_dir, a, k, y1)], CONCRETE, facing, LAYER_STAND, out);
			emit_face(cam, [stand_point(o, along, out_dir, a, k, y1), stand_point(o, along, out_dir, b, k, y1),
				stand_point(o, along, out_dir, b, k + 1, y1), stand_point(o, along, out_dir, a, k + 1, y1)], CONCRETE_TOP, UP_AXIS, LAYER_STAND, out);
		}
		var top = 1.3 + 0.7 * TIERS + 2.5;
		emit_face(cam, [stand_point(o, along, out_dir, a, TIERS, 1.3 + 0.7 * (TIERS - 1)), stand_point(o, along, out_dir, b, TIERS, 1.3 + 0.7 * (TIERS - 1)),
			stand_point(o, along, out_dir, b, TIERS, top), stand_point(o, along, out_dir, a, TIERS, top)], CONCRETE, facing, LAYER_STAND, out);
		emit_face(cam, [stand_point(o, along, out_dir, a, TIERS, top), stand_point(o, along, out_dir, b, TIERS, top),
			stand_point(o, along, out_dir, b, 2, top - 0.6), stand_point(o, along, out_dir, a, 2, top - 0.6)], ROOF, vec3(0, -1, 0), LAYER_STAND, out);
	}
	// The stand's two ends, closed, so nothing shows through under the tiers.
	var top_of = 1.3 + 0.7 * TIERS + 2.5;
	emit_face(cam, [stand_point(o, along, out_dir, 0, 0, 0), stand_point(o, along, out_dir, 0, TIERS, 0),
		stand_point(o, along, out_dir, 0, TIERS, top_of), stand_point(o, along, out_dir, 0, 0, 1.3)], CONCRETE, vec3_scale(along, -1), LAYER_STAND, out);
	emit_face(cam, [stand_point(o, along, out_dir, length, 0, 0), stand_point(o, along, out_dir, length, TIERS, 0),
		stand_point(o, along, out_dir, length, TIERS, top_of), stand_point(o, along, out_dir, length, 0, 1.3)], CONCRETE, along, LAYER_STAND, out);
	var cheer = room_smooth((t - S.goal_at - 0.2) / 0.3);
	// The crowd is lit once a colour a stand, from the stand's middle: a
	// block of it is too small for its own haze to show.
	var middle = vec3_add(o, vec3_add(vec3_scale(along, length / 2), vec3_scale(out_dir, TIERS / 2)));
	var lit = [];
	for (var l = 0; l < CROWD_COLOURS.length; l++) lit.push(shade(CROWD_COLOURS[l], BLACK, facing, middle, LIGHT, cam.eye));
	var n = 0;
	for (var k2 = 0; k2 < TIERS; k2++) {
		var y = 1.3 + 0.7 * k2;
		for (var c = 0.2; c + 1.7 < length; c += 2) {
			n++;
			var h = hash01(seed + n);
			var which = Math.floor(h * CROWD_COLOURS.length);
			var colour = CROWD_COLOURS[which];
			var hop = ROC_FANS[which] ? cheer * 0.3 * Math.max(0, math_sin(11 * t + 7 * h)) : 0;
			var tall = 0.6 + 0.3 * hash01(seed + n + 5000) + hop;
			var f = k2 + 0.45;
			var x0 = o.x + along.x * c + out_dir.x * f;
			var z0 = o.z + along.z * c + out_dir.z * f;
			emit_polygon(cam, [x0, y + hop, z0, x0 + along.x * 1.8, y + hop, z0 + along.z * 1.8,
				x0 + along.x * 1.8, y + tall, z0 + along.z * 1.8, x0 + along.x * 0.9, y + tall + 0.15, z0 + along.z * 0.9,
				x0, y + tall - 0.1, z0], lit[which], 1, 0, LAYER_CROWD, out);
		}
	}
}

// ROC's fans' flags in the end stand, raised once the ball is in and
// waved: a pole and a cloth of two stripes, each on its own beat.
var FAN_FLAGS = [[12.5, 2], [15.8, 4], [18.4, 1], [20.9, 5], [23.6, 3], [26.2, 6], [9.6, 3]];
var FLAG_PURPLE = ROC_PURPLE;
var FLAG_WHITE = rgb(0.85, 0.85, 0.85);
function emit_fan_flags(cam, t, out) {
	var S = PLAY;
	var up = room_smooth((t - S.goal_at - 0.6) / 0.8);
	if (up <= 0) return;
	for (var i = 0; i < FAN_FLAGS.length; i++) {
		var x = FAN_FLAGS[i][0];
		var tier = FAN_FLAGS[i][1];
		var z = -7 - tier - 0.5;
		var foot = vec3(x, 1.3 + 0.7 * tier + 0.6, z);
		var lean = 0.5 * math_sin(2.3 * t + 1.7 * i);
		var top = vec3_add(foot, vec3(lean * up, 2.4 * up, 0.25 * up));
		emit_line(cam, foot, top, 1.5, rgb(0.15, 0.15, 0.15), 1, LAYER_CROWD, out);
		var swing = 1.3 * math_cos(2.3 * t + 1.7 * i + 0.6);
		var tip = vec3_add(top, vec3(1.5 * up, -0.2 * up + 0.25 * swing * up, 0.5 * swing * up));
		var low = vec3_add(top, vec3(0, -0.9 * up, 0));
		var tip_low = vec3_add(tip, vec3(0, -0.9 * up, 0));
		var mid = vec3_lerp(top, low, 0.5);
		var tip_mid = vec3_lerp(tip, tip_low, 0.5);
		var n = flat_dir(vec3(-swing, 0, 1), Z_AXIS);
		emit_polygon(cam, [top.x, top.y, top.z, tip.x, tip.y, tip.z, tip_mid.x, tip_mid.y, tip_mid.z, mid.x, mid.y, mid.z],
			shade(FLAG_PURPLE, BLACK, n, top, LIGHT, cam.eye), 1, 0, LAYER_CROWD, out);
		emit_polygon(cam, [mid.x, mid.y, mid.z, tip_mid.x, tip_mid.y, tip_mid.z, tip_low.x, tip_low.y, tip_low.z, low.x, low.y, low.z],
			shade(i % 2 === 0 ? FLAG_WHITE : ROC_LIGHT, BLACK, n, top, LIGHT, cam.eye), 1, 0, LAYER_CROWD, out);
	}
}

// ── The frame ──

var STILL = null;

// The polygons to paint at `t` seconds on a `width` by `height` screen, in
// painter's order. `t` is the broadcast's clock (`timeline`): the live
// play, then the replay from behind the net, round and round.
function frame(t, width, height) {
	var S = play();
	if (STILL === null) STILL = still_draws();
	var tl = timeline(t);
	var now = tl.story;
	var pt = player_time(now);
	var cam = tl.shot === "far_side" ? far_side_camera_at(now, width, height)
		: tl.shot === "behind_net" ? behind_net_camera_at(now, width, height)
		: camera_at(pt, width, height);
	// A backdrop of the sky's horizon colour under everything, so no patch
	// of the screen keeps an earlier frame where nothing else is painted.
	var low = SKY_KEYS[SKY_KEYS.length - 1];
	var out = [{ pts: [0, 0, width, 0, width, height, 0, height], r: low[0], g: low[1], b: low[2], a: 1, add: 0, layer: LAYER_SKY, depth: 1e9 }];
	emit_sky(cam, out);
	emit_stand(cam, now, vec3(-46, 0, -7), X_AXIS, vec3(0, 0, -1), 74, 100, out);
	emit_stand(cam, now, vec3(-40, 0, -6), Z_AXIS, vec3(-1, 0, 0), 76, 9000, out);
	pitch_ground(cam, out);
	pitch_lines(cam, out);
	var ball = ball_at(now);
	var draws = [room_piece(SPHERE, ball, vec3(BALL_SIZE, BALL_SIZE, BALL_SIZE), quat_from_yaw(9 * now), rgb(0.9, 0.9, 0.88))];
	emit_blob(cam, ball, ball.y, 0.14, out);
	for (var i = 0; i < S.players.length; i++) {
		var p = S.players[i];
		var st = player_state(p, pt);
		var pose = player_pose(p, pt, st, ball, now);
		draws = join([draws, player_draws(p, st, pose)]);
		emit_blob(cam, st.root, pose.pelvis.y - 0.9, 0.42, out);
	}
	draws = join([draws, STILL]);
	for (var d = 0; d < draws.length; d++) emit_draw(cam, draws[d], LIGHT, out);
	emit_net(cam, now, ball, out);
	emit_flag(cam, now, out);
	emit_fan_flags(cam, now, out);
	if (tl.shot === S.pen.shot) emit_pen(cam, now, out);
	var fade = Math.max(1 - room_smooth(tl.wall / 0.35), room_smooth((tl.wall - (S.cycle - 0.45)) / 0.45));
	if (fade > 0.004) out.push({ pts: [0, 0, width, 0, width, height, 0, height], r: 0, g: 0, b: 0, a: Math.min(1, fade), add: 0, layer: LAYER_FADE, depth: 0 });
	var sting = stinger_at(tl.wall);
	if (sting >= 0) emit_stinger(sting, width, height, out);
	return painter_sort(out);
}
