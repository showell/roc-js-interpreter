// The robot campfire, a pure core: no DOM, no Math.random, no Map, no
// exceptions. `frame(t, width, height)` gives the polygons to paint at `t`
// seconds, in screen space, already in painter's order, each a plain
// record of numbers: { pts: [x0, y0, x1, y1, ...], r, g, b (0..255), a
// (0..1), add (1 for additive light, 0 for over), layer, depth }.
//
// Ported from Safari Walk (game/Campfire.roc, CampfireArt.roc, Camp.roc,
// CampCrew.roc, CampCrewArt.roc, WorkRobot.roc, WorkRobotArt.roc, Room.roc)
// and Rocco's linalg (Quat.roc, Vec3.roc) and particles (particles.odin).
// Each function keeps its Roc name in snake case behind its module's
// prefix (`Room.piece` is `draw_piece`), so a reader can map it back.
//
// The browser loads this as a classic script (its functions are globals);
// check.mjs loads it into a node vm context. Its sin, cos, tan, atan2, exp
// and pow are KavaScript's own (math_sin and the rest, kava/lib/math.kava),
// from math.js, which every loader puts in front of it, so this file and
// campfire.kava compute the same digits under node and in wasm.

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

// ── Colours ──

function rgb(r, g, b) { return { r: r, g: g, b: b }; }
var BLACK = { r: 0, g: 0, b: 0 };

// ── Room.roc: primitives set down, figures, easing curves ──

// The primitives, each a unit shape about its middle: a cube of side 1, a
// sphere of diameter 1, a cylinder and a cone of diameter 1 and height 1
// along y.
var CUBE = 0;
var SPHERE = 1;
var CYLINDER = 2;
var CONE = 3;

// The layers, painted in this order; within a layer, far before near.
var LAYER_SKY = 0;
var LAYER_STARS = 1;
var LAYER_GROUND = 2;
var LAYER_ROAD = 3;
var LAYER_DECAL = 4;
var LAYER_SCENE = 5;

// A Draw: a primitive at `pos`, sized `scale`, turned `rot`, its `tint`
// lit by the dusk and the fire, plus its own `glow`.
function draw_piece(shape, pos, size, rot, colour) {
	return { shape: shape, pos: pos, scale: size, rot: rot, tint: colour, glow: BLACK, layer: LAYER_SCENE };
}
function draw_block(pos, size, colour) { return draw_piece(CUBE, pos, size, quat_identity(), colour); }
function draw_rod(shape, a, b, width, colour) {
	var span = vec3_sub(b, a);
	var middle = vec3_scale(vec3_add(a, b), 0.5);
	return draw_piece(shape, middle, vec3(width, vec3_length(span), width),
		quat_between(vec3(0, 1, 0), vec3_normalize(span)), colour);
}
function room_lamp_glow(shape, pos, size, rot, glow) {
	var draw = draw_piece(shape, pos, size, rot, BLACK);
	draw.glow = glow;
	return draw;
}
function draw_moved(draw, pos, scale, rot) {
	return { shape: draw.shape, pos: pos, scale: scale, rot: rot, tint: draw.tint, glow: draw.glow, layer: draw.layer };
}
function draws_placed(root, turn, draws) {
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
function facing_turn(facing) {
	return quat_between(vec3(0, 0, 1), vec3_normalize(vec3(facing.x, 0, facing.z)));
}
function room_figure(root, facing, draws) { return draws_placed(root, facing_turn(facing), draws); }
function room_scale(c, k) { return { r: c.r * k, g: c.g * k, b: c.b * k }; }
function clamp01(t) { return Math.max(0, Math.min(1, t)); }
function smoothstep(t) { var c = clamp01(t); return c * c * (3 - 2 * c); }
function smootherstep(t) { var c = clamp01(t); return c * c * c * (c * (c * 6 - 15) + 10); }
function cycle_time(t, every) { return t - every * Math.floor(t / every); }

// Lists joined, as Roc's List.join.
function join(lists) {
	var out = [];
	for (var i = 0; i < lists.length; i++) {
		for (var j = 0; j < lists[i].length; j++) out.push(lists[i][j]);
	}
	return out;
}

// ── Camp.roc: where the crew camps, the company's colours and emblem ──

var CAMP_HEARTH = vec3(-6, 0, -286);
var CAMP_TRUCK_AT = vec3(CAMP_HEARTH.x - 4.6, 0, CAMP_HEARTH.z + 0.3);
var CAMP_TRUCK_FACING = vec3(0.5, 0, -1);
var COMPANY_RED = rgb(0.62, 0.05, 0.04);
var COMPANY_WHITE = rgb(0.84, 0.84, 0.8);
var X_AXIS = vec3(1, 0, 0);
var Z_AXIS = vec3(0, 0, 1);
var UP_AXIS = vec3(0, 1, 0);

function camp_emblem_leg(across, face, side) {
	return draw_piece(CUBE, vec3(side * 0.055 * across, -0.04 * across, face), vec3(0.06 * across, 0.6 * across, 0.01),
		quat_from_axis_angle(Z_AXIS, side * 0.17), COMPANY_RED);
}
function camp_emblem_brace(across, face, height, width) {
	return draw_block(vec3(0, height * across, face), vec3(width * across, 0.035 * across, 0.01), COMPANY_RED);
}
function camp_emblem_wave(across, face, side, out) {
	return draw_piece(CUBE, vec3(side * out * across, 0.33 * across, face), vec3(0.025 * across, 0.13 * across, 0.01),
		quat_from_axis_angle(Z_AXIS, side * 0.35), COMPANY_RED);
}

// The emblem, `across` metres wide, facing +z: a white disc, a red lattice
// tower on it, a red lamp at its top and the radio waves either side.
function camp_emblem_draws(across) {
	var face = 0.03 * across;
	return [
		draw_piece(CYLINDER, vec3(0, 0, 0), vec3(across, 0.05 * across, across),
			quat_from_axis_angle(X_AXIS, 1.5707964), COMPANY_WHITE),
		camp_emblem_leg(across, face, 1),
		camp_emblem_leg(across, face, -1),
		camp_emblem_brace(across, face, -0.18, 0.2),
		camp_emblem_brace(across, face, 0.05, 0.12),
		draw_block(vec3(0, 0.31 * across, face), vec3(0.025 * across, 0.16 * across, 0.01), COMPANY_RED),
		room_lamp_glow(CUBE, vec3(0, 0.4 * across, face), vec3(0.05 * across, 0.05 * across, 0.01), quat_identity(), rgb(2, 0.1, 0.05)),
		camp_emblem_wave(across, face, 1, 0.14),
		camp_emblem_wave(across, face, -1, 0.14),
		camp_emblem_wave(across, face, 1, 0.22),
		camp_emblem_wave(across, face, -1, 0.22),
	];
}

// ── CampCrew.roc: the stoke, the crew's places and their round ──

var CREW_ROUND_LENGTH = 9.5;
var CREW_STOKE_EVERY = 7.2;
var CREW_BLOW_AT = 1.75;
var CREW_DROP_AT = 2.9;
var CREW_ROBOT_SIZE = 1.4;

function crew_pulse(since, fade) {
	if (since < 0) return 0;
	return Math.min(1, since / 0.1) * (1 - smoothstep((since - 0.1) / fade));
}
function crew_settle(since) {
	if (since < 0 || since > 0.8) return 0;
	return 0.25 * Math.abs(math_sin(22 * since)) * (1 - since / 0.8);
}
// A share rising over `fade_in` from `from` and falling to 0 at `to`.
function eased_window(into, w) {
	return Math.min(smoothstep((into - w.from) / w.fade_in), smoothstep((w.to - into) / w.fade_out));
}
var CREW_TALKING = { from: 3.5, to: 5.8, fade_in: 0.3, fade_out: 0.4 };
var CREW_CHUCKLING = { from: 5.6, to: 8.8, fade_in: 0.35, fade_out: 0.9 };
var CREW_GLANCING = { from: 6.0, to: 8.6, fade_in: 0.5, fade_out: 0.6 };

// One stoke of the fire at `seconds`: the stick's wind, thrust, lever and
// back, and the fire's flare, burst of sparks and how far the logs shifted.
function crew_stoke(seconds) {
	var t = cycle_time(seconds + 1, CREW_STOKE_EVERY);
	var blow = (t - 1.25) / 0.5;
	var dropped = t - CREW_DROP_AT;
	var lever = t < CREW_DROP_AT ? smootherstep((t - 1.9) / 0.8) : 1 - smoothstep(dropped / 0.25);
	var lifted = t < CREW_DROP_AT ? smootherstep((t - 1.9) / 0.8) : 1 - smoothstep(dropped / 0.2);
	return {
		wind: smootherstep(t / 1),
		thrust: t < 1.25 ? 0 : (t < 1.75 ? blow * blow : 1),
		lever: lever,
		back: smootherstep((t - 3.2) / 1),
		flare: Math.max(crew_pulse(t - CREW_BLOW_AT, 1.6), 0.6 * crew_pulse(dropped, 1)) +
			0.25 * smoothstep((t - 1.9) / 0.8) * (1 - smoothstep(dropped / 0.4)),
		burst: Math.max(
			eased_window(t, { from: CREW_BLOW_AT, to: CREW_BLOW_AT + 0.3, fade_in: 0.04, fade_out: 0.12 }),
			0.6 * eased_window(t, { from: CREW_DROP_AT + 0.1, to: CREW_DROP_AT + 0.35, fade_in: 0.04, fade_out: 0.1 })),
		shifted: lifted + crew_settle(dropped - 0.2),
	};
}

function crew_acknowledge(eye) {
	var ahead = eye.z - CAMP_HEARTH.z;
	return Math.min(smoothstep((24 - ahead) / 2.5), smoothstep((ahead - 12) / 2.5));
}

function crew_around(x, z) { return vec3(CAMP_HEARTH.x + x, 0, CAMP_HEARTH.z + z); }
var CREW_DRINKER_PLACE = { root: crew_around(1.45, -1.55), facing: vec3(-0.5, 0, 0.85), size: CREW_ROBOT_SIZE };
var CREW_LAUGHER_PLACE = { root: crew_around(-1.6, -1.1), facing: vec3(1.6, 0, 1.1), size: 1.08 * CREW_ROBOT_SIZE };
var CREW_STOKER_PLACE = { root: crew_around(-0.25, -1.8), facing: vec3(0.25, 0, 1.8), size: 0.96 * CREW_ROBOT_SIZE };

function crew_set_down(place, draws) { return room_figure(place.root, place.facing, room_grown(place.size, draws)); }
function crew_target_in_frame(place, target) {
	var unturn = quat_conjugate(facing_turn(place.facing));
	return vec3_scale(quat_rotate(vec3_sub(target, place.root), unturn), 1 / place.size);
}
function crew_yaw_toward(place, target) {
	var local = crew_target_in_frame(place, target);
	return Math.max(-1.1, Math.min(1.1, math_atan2(local.x, local.z)));
}

function crew_bottle_up(round) {
	return round < 2.4 ? smootherstep(round / 0.9) : 1 - smootherstep((round - 2.4) / 0.8);
}

function crew_drinker_draws(round, eye) {
	var seen = crew_acknowledge(eye);
	var up = crew_bottle_up(round) * (1 - seen);
	var tip = up * smoothstep((round - 0.6) / 1.6);
	var talk = eased_window(round, CREW_TALKING) * (1 - seen);
	var wag = math_sin(11 * round);
	var nod = 0.12 * smoothstep((seen - 0.7) / 0.3) * Math.max(0, 1 - Math.abs(eye.z - CAMP_HEARTH.z - 17.5) / 3.5);
	var to_crew = crew_yaw_toward(CREW_DRINKER_PLACE, CREW_LAUGHER_PLACE.root) * Math.max(talk, eased_window(round, CREW_CHUCKLING));
	var resting = vec3(0.3 + 0.03 * wag * talk, 1.02 + 0.08 * talk + 0.05 * wag * talk, 0.3 + 0.06 * talk);
	var body = {
		pelvis: vec3(0.025 * math_sin(0.6 * round), 0.95, 0),
		stoop: -0.06 * tip,
		head: {
			yaw: to_crew + seen * (crew_yaw_toward(CREW_DRINKER_PLACE, eye) - to_crew),
			pitch: (0.1 - 0.2 * up - 0.45 * tip) * (1 - seen) + seen * 0.04 + nod,
		},
		hands: { left: resting, right: vec3(-0.26, 0.95, -0.03) },
		feet: { left: vec3(0.14, 0.09, 0.04), right: vec3(-0.13, 0.09, -0.03) },
		face_glow: 1 + 0.4 * talk,
	};
	// The bottle's neck goes to the mouth as it drinks.
	var drinking_axis = vec3_normalize(vec3(0, -(0.15 + 0.85 * tip), -1));
	var resting_axis = vec3_normalize(vec3(0.05, 1, 0.2));
	var at_mouth = vec3_sub(robot_mouth(body), vec3_scale(drinking_axis, 0.17));
	var hand = vec3_lerp(resting, at_mouth, up);
	var axis = vec3_normalize(vec3_lerp(resting_axis, drinking_axis, up));
	body.hands = { left: hand, right: body.hands.right };
	return crew_set_down(CREW_DRINKER_PLACE, join([
		robot_art_parts(CREW_ART_DRINKER, body),
		crew_art_beer(hand, axis, 1),
	]));
}

function crew_laugher_draws(round, seconds) {
	var laugh = eased_window(round, CREW_CHUCKLING);
	var shake = math_sin(2 * 3.1415927 * 3 * seconds);
	var pat = laugh * (0.5 + 0.5 * math_sin(2 * 3.1415927 * 1.4 * seconds));
	var pose = {
		pelvis: vec3(0, 0.63 + 0.008 * laugh * Math.abs(shake), -0.05),
		stoop: -0.14 - 0.14 * laugh + 0.03 * laugh * shake,
		head: {
			yaw: crew_yaw_toward(CREW_LAUGHER_PLACE, CREW_DRINKER_PLACE.root) * 0.8 * (1 - 0.4 * laugh),
			pitch: -0.05 - 0.22 * laugh + 0.04 * laugh * shake,
		},
		hands: {
			left: vec3_lerp(vec3(0.2, 0.67, 0.2), vec3(0.07, 0.84, 0.2), laugh),
			right: vec3(-0.24, 0.67 + 0.08 * pat, 0.24),
		},
		feet: { left: vec3(0.24, 0.09, 0.5), right: vec3(-0.25, 0.09, 0.46) },
		face_glow: 1 + 0.8 * laugh * (0.7 + 0.3 * shake),
	};
	return crew_set_down(CREW_LAUGHER_PLACE, robot_art_parts(CREW_ART_LAUGHER, pose));
}

function crew_hold(stoop, rise, lean, pitch, hand, tip) {
	return { body: { stoop: stoop, rise: rise, lean: lean, pitch: pitch }, hand: hand, tip: tip };
}
function crew_hold_between(a, b, share) {
	return crew_hold(
		a.body.stoop + (b.body.stoop - a.body.stoop) * share,
		a.body.rise + (b.body.rise - a.body.rise) * share,
		a.body.lean + (b.body.lean - a.body.lean) * share,
		a.body.pitch + (b.body.pitch - a.body.pitch) * share,
		vec3_lerp(a.hand, b.hand, share),
		vec3_lerp(a.tip, b.tip, share));
}

function crew_stoker_draws(round, seconds) {
	var now = crew_stoke(seconds);
	var busy = Math.min(1, now.wind + now.thrust) * (1 - now.back);
	var glance = eased_window(round, CREW_GLANCING) * (1 - busy);
	var stir = 0.03 * (1 - busy) * math_sin(3 * seconds);
	var fire = crew_target_in_frame(CREW_STOKER_PLACE, CAMP_HEARTH);
	var resting = crew_hold(0.32, 0.55, -0.05, 0.5, vec3(-0.3, 0.74, 0.38), vec3(fire.x - 0.1 + stir, 0.13, fire.z - 0.32));
	var wound = crew_hold(0.16, 0.61, -0.08, 0.38, vec3(-0.36, 1.0, 0.2), vec3(fire.x - 0.3, 0.78, fire.z - 0.3));
	var driven = crew_hold(0.56, 0.57, 0.06, 0.62, vec3(-0.26, 0.6, 0.6), vec3(fire.x, 0.03, fire.z - 0.02));
	var levered = crew_hold(0.5, 0.56, 0.05, 0.58, vec3(-0.26, 0.5, 0.58), vec3(fire.x + 0.05, 0.28, fire.z + 0.15));
	var held = crew_hold_between(crew_hold_between(crew_hold_between(crew_hold_between(
		resting, wound, now.wind), driven, now.thrust), levered, now.lever), resting, now.back);
	var pose = {
		pelvis: vec3(0, held.body.rise, held.body.lean),
		stoop: held.body.stoop - 0.15 * glance,
		head: { yaw: crew_yaw_toward(CREW_STOKER_PLACE, CREW_LAUGHER_PLACE.root) * glance, pitch: held.body.pitch - 0.5 * glance },
		hands: { left: vec3(0.13, 0.6, 0.2 + 0.08 * now.thrust * (1 - now.back)), right: held.hand },
		feet: { left: vec3(0.15, 0.09, -0.42), right: vec3(-0.16, 0.09, 0.32) },
		face_glow: 1,
	};
	var hot = 1 + 1.5 * now.thrust * (1 - 0.6 * now.back);
	return crew_set_down(CREW_STOKER_PLACE, join([
		robot_art_parts(CREW_ART_STOKER, pose),
		crew_art_stick(pose.hands.right, held.tip, hot),
	]));
}

// The three robots, the reel, the cooler and the empty bottle.
function crew_figures(seconds, eye) {
	var round = cycle_time(seconds, CREW_ROUND_LENGTH);
	return join([
		crew_drinker_draws(round, eye),
		crew_laugher_draws(round, seconds),
		crew_stoker_draws(round, seconds),
		crew_art_reel(CREW_LAUGHER_PLACE.root, CREW_LAUGHER_PLACE.size),
		crew_art_cooler(crew_around(1.95, -0.55), 0.4),
		crew_art_empty_bottle(crew_around(-0.75, -2.0)),
	]);
}

// ── CampCrewArt.roc: the robots' paint, the bottles, reel, cooler, stick ──

var FACE_GRILLE = 0;
var FACE_EYES = 1;
var FACE_VISOR = 2;

var CREW_ART_DRINKER = { paint: rgb(0.3, 0.33, 0.2), trim: rgb(0.1, 0.1, 0.09), vest: rgb(0.95, 0.36, 0.04), face: FACE_VISOR, glow: rgb(1.0, 2.0, 1.3) };
var CREW_ART_LAUGHER = { paint: rgb(0.62, 0.47, 0.1), trim: rgb(0.12, 0.12, 0.13), vest: rgb(0.95, 0.4, 0.05), face: FACE_GRILLE, glow: rgb(2.6, 1.5, 0.4) };
var CREW_ART_STOKER = { paint: rgb(0.18, 0.27, 0.42), trim: rgb(0.08, 0.09, 0.11), vest: rgb(0.55, 0.85, 0.08), face: FACE_EYES, glow: rgb(0.6, 1.9, 2.4) };

var BOTTLE_GLASS = rgb(0.3, 0.13, 0.03);
var AMBER_GLINT = rgb(0.4, 0.15, 0.02);

function crew_art_cylinder(y, across, tall, colour) {
	return draw_piece(CYLINDER, vec3(0, y, 0), vec3(across, tall, across), quat_identity(), colour);
}
function crew_art_glinting(draw) { draw.glow = AMBER_GLINT; return draw; }
function crew_art_bottle_parts() {
	return [
		crew_art_glinting(crew_art_cylinder(0, 0.065, 0.15, BOTTLE_GLASS)),
		crew_art_cylinder(-0.005, 0.068, 0.075, rgb(0.9, 0.85, 0.68)),
		crew_art_glinting(draw_piece(SPHERE, vec3(0, 0.075, 0), vec3(0.065, 0.05, 0.065), quat_identity(), BOTTLE_GLASS)),
		crew_art_glinting(crew_art_cylinder(0.125, 0.026, 0.07, BOTTLE_GLASS)),
		crew_art_cylinder(0.163, 0.03, 0.012, rgb(0.6, 0.48, 0.15)),
	];
}
function crew_art_beer(grip, axis, size) {
	return draws_placed(grip, quat_between(UP_AXIS, axis), room_grown(size, crew_art_bottle_parts()));
}
function crew_art_reel(at, size) {
	var wood = rgb(0.36, 0.25, 0.14);
	return draws_placed(at, quat_identity(), room_grown(size, [
		crew_art_cylinder(0.03, 0.85, 0.05, wood),
		crew_art_cylinder(0.31, 0.36, 0.52, wood),
		crew_art_cylinder(0.31, 0.48, 0.3, rgb(0.04, 0.04, 0.04)),
		crew_art_cylinder(0.59, 0.85, 0.05, wood),
	]));
}
function crew_art_cooler(at, turn) {
	return join([
		draws_placed(at, quat_from_yaw(turn), room_grown(1.3, [
			draw_block(vec3(0, 0.19, 0), vec3(0.56, 0.36, 0.36), rgb(0.55, 0.06, 0.05)),
			draw_block(vec3(0, 0.39, 0), vec3(0.58, 0.06, 0.38), COMPANY_WHITE),
			draw_block(vec3(0, 0.44, 0), vec3(0.3, 0.03, 0.05), rgb(0.1, 0.1, 0.1)),
		])),
		crew_art_beer(vec3_add(at, vec3(0.18, 0.72, 0.06)), UP_AXIS, 1.4),
	]);
}
function crew_art_empty_bottle(at) {
	return crew_art_beer(vec3(at.x, 0.046, at.z), vec3_normalize(vec3(1, 0, 0.35)), 1.4);
}
function crew_art_stick(grip, tip, hot) {
	var along = vec3_normalize(vec3_sub(tip, grip));
	var back = vec3_sub(grip, vec3_scale(along, 0.3));
	var charred = vec3_lerp(grip, tip, 0.85);
	return [
		draw_rod(CYLINDER, back, charred, 0.045, rgb(0.42, 0.29, 0.16)),
		draw_rod(CYLINDER, charred, tip, 0.038, rgb(0.04, 0.03, 0.03)),
		room_lamp_glow(SPHERE, tip, vec3(0.05, 0.05, 0.05), quat_identity(), room_scale(rgb(3.0, 0.8, 0.1), hot)),
	];
}

// ── WorkRobot.roc: the pose and the skeleton it hangs on ──

var ROBOT_NECK_TOP = vec3(0, 0.66, 0);
var ROBOT_ARM_BONE = 0.32;
var ROBOT_LEG_BONE = 0.44;
var ROBOT_MOUTH_ON_HEAD = vec3(0, 0.09, 0.13);
var LEFT = 1;
var RIGHT = -1;

function robot_shoulder(side) { return vec3(0.25 * side, 0.53, 0); }
function robot_hip(side) { return vec3(0.11 * side, -0.02, 0); }
function robot_lean(pose) { return quat_from_axis_angle(X_AXIS, pose.stoop); }
function robot_head_turn(pose) {
	var look = quat_mul(quat_from_yaw(pose.head.yaw), quat_from_axis_angle(X_AXIS, pose.head.pitch));
	return quat_mul(robot_lean(pose), look);
}
function robot_on_torso(pose, local) { return vec3_add(pose.pelvis, quat_rotate(local, robot_lean(pose))); }
function robot_mouth(pose) {
	return vec3_add(robot_on_torso(pose, ROBOT_NECK_TOP), quat_rotate(ROBOT_MOUTH_ON_HEAD, robot_head_turn(pose)));
}
// A two-bone limb from `from` toward `to`: its joint, bent toward `pole`.
function limb_bend(from, to, bone, pole) {
	var span = vec3_sub(to, from);
	var reach = Math.min(vec3_length(span), 1.98 * bone);
	var along = vec3_normalize(span);
	var pole_along = vec3_scale(along, vec3_dot(pole, along));
	var out = vec3_normalize(vec3_sub(pole, pole_along));
	var rise = Math.sqrt(bone * bone - 0.25 * reach * reach);
	var middle = vec3_add(from, vec3_scale(along, 0.5 * reach));
	return { joint: vec3_add(middle, vec3_scale(out, rise)), end: vec3_add(from, vec3_scale(along, reach)) };
}

// ── WorkRobotArt.roc: how a worker robot looks ──

var BARE_STEEL = rgb(0.55, 0.55, 0.56);
var REFLECTIVE = rgb(0.78, 0.8, 0.8);
var LEATHER = rgb(0.2, 0.12, 0.06);
var RUBBER = rgb(0.05, 0.05, 0.05);
var GLOVE = rgb(0.5, 0.38, 0.22);
var VISOR_BLACK = rgb(0.01, 0.01, 0.012);
var TAPE_YELLOW = rgb(0.75, 0.6, 0.05);
var HANDLE_WOOD = rgb(0.4, 0.26, 0.12);
var EYE_BRIGHT = 4.0;
var NO_NUDGE = vec3(0, 0, 0);

function robot_art_swell(a, b, share, across, long, nudge, colour) {
	var along = vec3_normalize(vec3_sub(b, a));
	return draw_piece(SPHERE, vec3_add(vec3_lerp(a, b, share), nudge), vec3(across, long, across), quat_between(UP_AXIS, along), colour);
}
function robot_art_sphere(pos, size, colour) { return draw_piece(SPHERE, pos, size, quat_identity(), colour); }
function robot_art_cylinder(pos, size, colour) { return draw_piece(CYLINDER, pos, size, quat_identity(), colour); }

function robot_art_torso_draws(build) {
	return join([
		[
			robot_art_sphere(vec3(0, 0.02, 0), vec3(0.29, 0.18, 0.21), build.trim),
			robot_art_cylinder(vec3(0, 0.2, 0), vec3(0.2, 0.24, 0.16), build.trim),
			robot_art_cylinder(vec3(0, 0.62, 0), vec3(0.09, 0.1, 0.09), build.trim),
			robot_art_sphere(vec3(0, 0.42, 0), vec3(0.44, 0.34, 0.26), build.paint),
			robot_art_sphere(vec3(0, 0.53, -0.02), vec3(0.42, 0.13, 0.22), build.paint),
			robot_art_sphere(vec3(0.075, 0.47, 0.07), vec3(0.17, 0.14, 0.13), build.paint),
			robot_art_sphere(vec3(-0.075, 0.47, 0.07), vec3(0.17, 0.14, 0.13), build.paint),
			robot_art_sphere(vec3(0, 0.3, 0.03), vec3(0.17, 0.16, 0.15), build.paint),
			robot_art_sphere(vec3(0.215, 0.595, 0.02), vec3(0.07, 0.025, 0.08), BARE_STEEL),
			robot_art_cylinder(vec3(0, 0.36, 0), vec3(0.46, 0.24, 0.3), build.vest),
			robot_art_cylinder(vec3(0, 0.12, 0), vec3(0.25, 0.06, 0.2), LEATHER),
			draw_block(vec3(0.13, 0.07, 0.07), vec3(0.06, 0.1, 0.08), LEATHER),
			draw_block(vec3(-0.13, 0.07, 0.05), vec3(0.06, 0.09, 0.09), LEATHER),
			draw_rod(CYLINDER, vec3(-0.15, 0.1, -0.05), vec3(-0.16, -0.13, -0.04), 0.025, HANDLE_WOOD),
			robot_art_cylinder(vec3(0, 0.3, 0), vec3(0.47, 0.03, 0.31), REFLECTIVE),
			robot_art_cylinder(vec3(0, 0.42, 0), vec3(0.47, 0.03, 0.31), REFLECTIVE),
			draw_block(vec3(0, 0.36, 0.152), vec3(0.06, 0.25, 0.01), build.paint),
			draw_block(vec3(-0.15, 0.11, -0.06), vec3(0.04, 0.03, 0.1), BARE_STEEL),
			draw_piece(CYLINDER, vec3(0.15, 0.1, -0.06), vec3(0.06, 0.035, 0.06), quat_from_axis_angle(Z_AXIS, 1.5707964), TAPE_YELLOW),
		],
		draws_placed(vec3(0, 0.37, -0.155), quat_from_yaw(3.1415927), camp_emblem_draws(0.13)),
	]);
}

function robot_art_pod(build, side) {
	return draw_piece(CYLINDER, vec3(0.1 * side, 0.13, 0), vec3(0.06, 0.025, 0.06), quat_from_axis_angle(Z_AXIS, 1.5707964), build.trim);
}

function robot_art_head_draws(build, face_glow) {
	var white = COMPANY_WHITE;
	return join([
		[
			robot_art_sphere(vec3(0, 0.135, 0), vec3(0.19, 0.23, 0.21), build.paint),
			robot_art_sphere(vec3(0, 0.075, 0.025), vec3(0.15, 0.11, 0.17), build.paint),
			robot_art_pod(build, 1),
			robot_art_pod(build, -1),
			robot_art_sphere(vec3(0, 0.15, 0.04), vec3(0.17, 0.08, 0.16), VISOR_BLACK),
			robot_art_sphere(vec3(0, 0.25, -0.005), vec3(0.24, 0.14, 0.26), white),
			robot_art_cylinder(vec3(0, 0.235, 0.02), vec3(0.28, 0.014, 0.31), white),
			draw_block(vec3(0, 0.32, -0.005), vec3(0.035, 0.025, 0.22), white),
			draw_block(vec3(0, 0.275, 0.118), vec3(0.09, 0.028, 0.012), COMPANY_RED),
		],
		robot_art_face_lights(build, face_glow),
	]);
}

function robot_art_eye(build, face_glow, side, size) {
	return room_lamp_glow(SPHERE, vec3(0.042 * side, 0.155, 0.116), size, quat_identity(), room_scale(build.glow, EYE_BRIGHT * face_glow));
}

function robot_art_face_lights(build, face_glow) {
	var round = vec3(0.05, 0.05, 0.022);
	var oval = vec3(0.062, 0.036, 0.022);
	if (build.face === FACE_GRILLE) {
		return [
			robot_art_eye(build, face_glow, 1, round),
			robot_art_eye(build, face_glow, -1, round),
			room_lamp_glow(CUBE, vec3(0, 0.087, 0.11), vec3(0.07, 0.018, 0.01), quat_identity(), room_scale(build.glow, 0.35 * face_glow)),
		];
	}
	var size = build.face === FACE_EYES ? round : oval;
	return [robot_art_eye(build, face_glow, 1, size), robot_art_eye(build, face_glow, -1, size)];
}

function robot_art_arm_draws(build, from, to, side) {
	var limb = limb_bend(from, to, ROBOT_ARM_BONE, vec3(0.7 * side, -0.4, -0.6));
	var joint = limb.joint;
	var end = limb.end;
	var toward = vec3_normalize(vec3_sub(end, joint));
	var palm = vec3_add(end, vec3_scale(toward, 0.045));
	return [
		robot_art_sphere(from, vec3(0.15, 0.14, 0.15), build.paint),
		draw_rod(CYLINDER, from, joint, 0.075, build.paint),
		robot_art_swell(from, joint, 0.45, 0.1, 0.2, NO_NUDGE, build.paint),
		draw_rod(CYLINDER, joint, end, 0.065, build.paint),
		robot_art_swell(joint, end, 0.3, 0.085, 0.17, NO_NUDGE, build.paint),
		robot_art_sphere(joint, vec3(0.075, 0.075, 0.075), build.trim),
		draw_piece(SPHERE, palm, vec3(0.085, 0.11, 0.065), quat_between(UP_AXIS, toward), GLOVE),
	];
}

function robot_art_leg_draws(build, from, to, side) {
	var limb = limb_bend(from, to, ROBOT_LEG_BONE, vec3(0.12 * side, 0, 1));
	var joint = limb.joint;
	var end = limb.end;
	return [
		draw_rod(CYLINDER, from, joint, 0.1, build.paint),
		robot_art_swell(from, joint, 0.45, 0.13, 0.3, NO_NUDGE, build.paint),
		draw_rod(CYLINDER, joint, end, 0.075, build.paint),
		robot_art_swell(joint, end, 0.32, 0.1, 0.22, vec3(0, 0, -0.02), build.paint),
		robot_art_sphere(joint, vec3(0.09, 0.09, 0.09), build.trim),
		robot_art_sphere(vec3_add(joint, vec3(0, -0.01, 0.045)), vec3(0.1, 0.12, 0.05), RUBBER),
		robot_art_cylinder(vec3_add(end, vec3(0, 0.01, 0)), vec3(0.1, 0.08, 0.1), RUBBER),
		robot_art_sphere(vec3_add(end, vec3(0, -0.04, 0.05)), vec3(0.12, 0.1, 0.25), RUBBER),
	];
}

// The robot built by `build`, in `pose`, in its own frame (+z its front).
function robot_art_parts(build, pose) {
	return join([
		draws_placed(pose.pelvis, robot_lean(pose), robot_art_torso_draws(build)),
		draws_placed(robot_on_torso(pose, ROBOT_NECK_TOP), robot_head_turn(pose), robot_art_head_draws(build, pose.face_glow)),
		robot_art_arm_draws(build, robot_on_torso(pose, robot_shoulder(LEFT)), pose.hands.left, LEFT),
		robot_art_arm_draws(build, robot_on_torso(pose, robot_shoulder(RIGHT)), pose.hands.right, RIGHT),
		robot_art_leg_draws(build, robot_on_torso(pose, robot_hip(LEFT)), pose.feet.left, LEFT),
		robot_art_leg_draws(build, robot_on_torso(pose, robot_hip(RIGHT)), pose.feet.right, RIGHT),
	]);
}

// ── Campfire.roc: the fire's state, its light ──

function campfire_state(seconds) {
	var stoke = crew_stoke(seconds);
	var flicker = 0.12 * math_sin(7.3 * seconds) + 0.08 * math_sin(13.1 * seconds + 1.3) + 0.05 * math_sin(23.9 * seconds + 0.4);
	return { heat: 1 + flicker + 0.85 * stoke.flare, flare: stoke.flare, burst: stoke.burst, shifted: stoke.shifted };
}

var FIRELIGHT = rgb(5.4, 2.3, 0.65);
var LIGHT_REACH = 11;
var OVER_FIRE = vec3(CAMP_HEARTH.x, 0.9, CAMP_HEARTH.z);

// ── CampfireArt.roc: the hearth and the fire's particle sources ──

// A fixed pseudo-random number from 0 to 1 for `seed`.
function campfire_art_hash(seed) {
	var spread = math_sin(seed * 12.9898) * 43758.5453;
	return spread - Math.floor(spread);
}

function campfire_art_at(x, y, z) { return vec3_add(CAMP_HEARTH, vec3(x, y, z)); }

function campfire_art_hearth(heat, shifted) {
	var soot = rgb(0.27, 0.26, 0.24);
	var bark = rgb(0.2, 0.12, 0.06);
	var out = [];
	var dirt = draw_piece(CYLINDER, campfire_art_at(0, 0.005, 0), vec3(4.2, 0.01, 4.2), quat_identity(), rgb(0.2, 0.16, 0.11));
	dirt.layer = LAYER_DECAL;
	var ash = draw_piece(CYLINDER, campfire_art_at(0, 0.012, 0), vec3(1.5, 0.01, 1.5), quat_identity(), rgb(0.07, 0.065, 0.06));
	ash.layer = LAYER_DECAL;
	out.push(dirt);
	out.push(ash);
	out.push(room_lamp_glow(SPHERE, campfire_art_at(0, 0.03, 0), vec3(0.7, 0.08, 0.7), quat_identity(), room_scale(rgb(1.6, 0.4, 0.05), heat)));
	for (var s = 0; s < 9; s++) {
		var turn = 6.2831853 * s / 9;
		var size = 0.8 + 0.4 * campfire_art_hash(s + 3);
		out.push(draw_piece(SPHERE, campfire_art_at(0.58 * math_cos(turn), 0.04, 0.58 * math_sin(turn)),
			vec3(0.24 * size, 0.15 * size, 0.2 * size), quat_from_yaw(turn + campfire_art_hash(s)), soot));
	}
	for (var l = 0; l < 5; l++) {
		var log_turn = 6.2831853 * l / 5 + 0.3;
		var lurch = shifted * (0.6 + 0.8 * campfire_art_hash(l + 7));
		out.push(draw_rod(CYLINDER,
			campfire_art_at(0.36 * math_cos(log_turn), 0.04, 0.36 * math_sin(log_turn)),
			campfire_art_at(0.04 * math_cos(log_turn) + 0.04 * lurch, 0.46 + 0.16 * lurch, 0.04 * math_sin(log_turn) + 0.12 * lurch),
			0.09, bark));
	}
	var firewood = [[0, 0], [0.12, 0.08], [0.06, 0.19]];
	for (var w = 0; w < firewood.length; w++) {
		var across = firewood[w][0];
		var up = firewood[w][1];
		out.push(draw_rod(CYLINDER, campfire_art_at(-0.6 + across, 0.06 + up, 1.45), campfire_art_at(0.1 + across, 0.06 + up, 1.75), 0.11, bark));
	}
	for (var f = 0; f < 5; f++) {
		var foot_turn = 6.2831853 * f / 5 + 0.3;
		out.push(room_lamp_glow(CUBE, campfire_art_at(0.3 * math_cos(foot_turn), 0.08, 0.3 * math_sin(foot_turn)),
			vec3(0.08, 0.06, 0.08), quat_from_yaw(foot_turn), room_scale(rgb(2.4, 0.55, 0.06), heat)));
	}
	return out;
}

// The emitters, as Rocco's Emitter records. `rate_most` is ours: the
// highest rate the source ever asks for, which spaces its particle slots.
var BLEND_ALPHA = 0;
var BLEND_ADD = 1;

function campfire_art_flames(fire) {
	return {
		seed: 61, blend: BLEND_ADD, pos: campfire_art_at(0, 0.15, 0), rate: 80 * fire.heat, rate_most: 200,
		lifetime: 0.85 + 0.25 * fire.flare, start_size: 0.42 + 0.3 * fire.flare, end_size: 0.06,
		start_colour: { r: 2 * fire.heat, g: 0.8 * fire.heat, b: 0.16, a: 0.38 }, end_colour: { r: 0.8, g: 0.12, b: 0.02, a: 0 },
		velocity: vec3(0, 0.75 + 0.9 * fire.flare, 0), velocity_spread: vec3(0.12, 0.25, 0.12), acceleration: vec3(0, 0.9, 0),
		drag: 0, spawn_radius: 0.22, swirl: 0.8, outward: -0.2,
	};
}
function campfire_art_core(fire) {
	return {
		seed: 67, blend: BLEND_ADD, pos: campfire_art_at(0, 0.08, 0), rate: 30, rate_most: 30,
		lifetime: 0.5, start_size: 0.26, end_size: 0.12,
		start_colour: { r: 2.6 * fire.heat, g: 1.4 * fire.heat, b: 0.4, a: 0.35 }, end_colour: { r: 1.4, g: 0.35, b: 0.04, a: 0 },
		velocity: vec3(0, 0.25, 0), velocity_spread: vec3(0.08, 0.08, 0.08), acceleration: vec3(0, 0, 0),
		drag: 0, spawn_radius: 0.2, swirl: 0, outward: 0,
	};
}
function campfire_art_sparks(fire) {
	return {
		seed: 71, blend: BLEND_ADD, pos: campfire_art_at(0, 0.3, 0), rate: 3 + 30 * Math.max(0, fire.shifted), rate_most: 45,
		lifetime: 1.8, start_size: 0.035, end_size: 0.02,
		start_colour: { r: 5, g: 2, b: 0.4, a: 1 }, end_colour: { r: 2, g: 0.35, b: 0.05, a: 0 },
		velocity: vec3(0, 1.6, 0), velocity_spread: vec3(0.35, 0.6, 0.35), acceleration: vec3(0, -0.25, 0),
		drag: 0.5, spawn_radius: 0.18, swirl: 1.2, outward: 0.15,
	};
}
function campfire_art_shower(fire) {
	return {
		seed: 79, blend: BLEND_ADD, pos: campfire_art_at(0, 0.25, 0), rate: 650 * fire.burst, rate_most: 650,
		lifetime: 1.5, start_size: 0.07, end_size: 0.03,
		start_colour: { r: 7, g: 3, b: 0.6, a: 1 }, end_colour: { r: 2.2, g: 0.4, b: 0.05, a: 0 },
		velocity: vec3(0, 3, 0), velocity_spread: vec3(1, 1.1, 1), acceleration: vec3(0, -1.4, 0),
		drag: 0.6, spawn_radius: 0.25, swirl: 0.6, outward: 0.3,
	};
}
function campfire_art_smoke(fire) {
	return {
		seed: 73, blend: BLEND_ALPHA, pos: campfire_art_at(0, 0.95, 0), rate: 3.2, rate_most: 3.2,
		lifetime: 7, start_size: 0.35, end_size: 2.6,
		start_colour: { r: 0.3, g: 0.2, b: 0.14, a: 0.2 }, end_colour: { r: 0.11, g: 0.1, b: 0.11, a: 0 },
		velocity: vec3(-0.12, 0.55, -0.04), velocity_spread: vec3(0.08, 0.1, 0.08), acceleration: vec3(-0.04, 0.03, 0),
		drag: 0.12, spawn_radius: 0, swirl: 0.25, outward: 0.08,
	};
}

var EMITTER_FLAMES = 0;
var EMITTER_CORE = 1;
var EMITTER_SPARKS = 2;
var EMITTER_SHOWER = 3;
var EMITTER_SMOKE = 4;
var EMITTER_COUNT = 5;

function campfire_emitter(kind, fire) {
	if (kind === EMITTER_FLAMES) return campfire_art_flames(fire);
	if (kind === EMITTER_CORE) return campfire_art_core(fire);
	if (kind === EMITTER_SPARKS) return campfire_art_sparks(fire);
	if (kind === EMITTER_SHOWER) return campfire_art_shower(fire);
	return campfire_art_smoke(fire);
}

// ── Particles (Rocco's particles.odin), made stateless ──
//
// Rocco keeps a pool and steps it each frame. Here a source's particles
// sit in slots `1 / rate_most` seconds apart; slot j is born at
// j / rate_most, lives if a seeded draw falls under the rate its source
// asked for at that moment, and is integrated from birth to now in a few
// fixed steps, so a frame depends on t alone.

var PARTICLE_STEPS = 6;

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
// The `k`th draw of slot `j` of the source seeded `seed`, from -1 to 1, as
// Rocco's particle_random gives.
function particle_random(seed, j, k) {
	return mix32(Math.imul(seed, 0x9e3779b1) ^ Math.imul(j, 0x85ebca77) ^ Math.imul(k + 1, 0xc2b2ae3d)) * 2 - 1;
}

// The swirl about the upright line through the source, and the outward drift.
function particle_about_axis(p, e, step) {
	if (e.swirl === 0 && e.outward === 0) return p;
	var ox = p.x - e.pos.x;
	var oz = p.z - e.pos.z;
	var reach = Math.sqrt(ox * ox + oz * oz);
	if (reach === 0) return p;
	var turn = e.swirl * step;
	var c = math_cos(turn);
	var s = math_sin(turn);
	var tx = ox * c + oz * s;
	var tz = -ox * s + oz * c;
	var k = Math.max(0, reach + e.outward * step) / reach;
	return vec3(e.pos.x + tx * k, p.y, e.pos.z + tz * k);
}

// Particle `j` of source `kind`, born at `born`, `age` seconds on; null
// when its slot stays empty.
function particle_at(kind, j, born, age) {
	var e = campfire_emitter(kind, campfire_state(born));
	if (age >= e.lifetime) return null;
	if ((particle_random(e.seed, j, 5) + 1) / 2 >= e.rate / e.rate_most) return null;
	var v = vec3(
		e.velocity.x + particle_random(e.seed, j, 0) * e.velocity_spread.x,
		e.velocity.y + particle_random(e.seed, j, 1) * e.velocity_spread.y,
		e.velocity.z + particle_random(e.seed, j, 2) * e.velocity_spread.z);
	var p = e.pos;
	if (e.spawn_radius > 0) {
		var angle = (particle_random(e.seed, j, 3) + 1) * Math.PI;
		var reach = e.spawn_radius * Math.sqrt((particle_random(e.seed, j, 4) + 1) / 2);
		p = vec3(p.x + reach * math_cos(angle), p.y, p.z + reach * math_sin(angle));
	}
	var step = age / PARTICLE_STEPS;
	for (var i = 0; i < PARTICLE_STEPS; i++) {
		v = vec3_add(v, vec3_scale(e.acceleration, step));
		v = vec3_scale(v, 1 / (1 + e.drag * step));
		p = vec3_add(p, vec3_scale(v, step));
		p = particle_about_axis(p, e, step);
	}
	var share = age / e.lifetime;
	return {
		pos: p,
		size: e.start_size + (e.end_size - e.start_size) * share,
		r: e.start_colour.r + (e.end_colour.r - e.start_colour.r) * share,
		g: e.start_colour.g + (e.end_colour.g - e.start_colour.g) * share,
		b: e.start_colour.b + (e.end_colour.b - e.start_colour.b) * share,
		a: e.start_colour.a + (e.end_colour.a - e.start_colour.a) * share,
		blend: e.blend,
	};
}

// Every live particle of every source at `t`.
function particles_at(t) {
	var out = [];
	for (var kind = 0; kind < EMITTER_COUNT; kind++) {
		var e = campfire_emitter(kind, campfire_state(t));
		var longest = kind === EMITTER_FLAMES ? 1.1 : e.lifetime;
		var first = Math.floor((t - longest) * e.rate_most) + 1;
		var last = Math.floor(t * e.rate_most);
		for (var j = first; j <= last; j++) {
			var born = j / e.rate_most;
			var p = particle_at(kind, j, born, t - born);
			if (p !== null) out.push(p);
		}
	}
	return out;
}

// ── The backdrop (ours, not Safari Walk's): trees, rocks and the truck ──

var PINE_BARK = rgb(0.16, 0.11, 0.07);
var PINE_NEEDLES = rgb(0.06, 0.13, 0.07);
var ROCK_GREY = rgb(0.3, 0.29, 0.27);

function backdrop_pine(at, tall) {
	var out = [draw_piece(CYLINDER, vec3_add(at, vec3(0, 0.3 * tall, 0)), vec3(0.16 * tall, 0.6 * tall, 0.16 * tall), quat_identity(), PINE_BARK)];
	for (var tier = 0; tier < 3; tier++) {
		var wide = (0.75 - 0.18 * tier) * tall;
		out.push(draw_piece(CONE, vec3_add(at, vec3(0, (0.55 + 0.32 * tier) * tall, 0)), vec3(wide, 0.55 * tall, wide), quat_from_yaw(tier), PINE_NEEDLES));
	}
	return out;
}

function backdrop_trees() {
	var out = [];
	for (var i = 0; i < 40 && out.length < 18 * 4; i++) {
		var turn = 6.2831853 * campfire_art_hash(i + 11.5);
		var far = 10 + 24 * campfire_art_hash(i + 31.5);
		var at = vec3(CAMP_HEARTH.x + far * math_sin(turn), 0, CAMP_HEARTH.z + far * math_cos(turn));
		var near_road = Math.abs(at.x) < 4.5;
		var by_camera = at.z - CAMP_HEARTH.z > 2 && far < 16;
		if (!near_road && !by_camera) out = join([out, backdrop_pine(at, 3.2 + 2.6 * campfire_art_hash(i + 51.5))]);
	}
	return out;
}

function backdrop_rocks() {
	var out = [];
	for (var i = 0; i < 9; i++) {
		var turn = 6.2831853 * campfire_art_hash(i + 71.5);
		var far = 4 + 6 * campfire_art_hash(i + 81.5);
		var size = 0.3 + 0.6 * campfire_art_hash(i + 91.5);
		var at = vec3(CAMP_HEARTH.x + far * math_sin(turn), 0.15 * size, CAMP_HEARTH.z + far * math_cos(turn));
		var by_truck = far * math_sin(turn) < -3 && Math.abs(far * math_cos(turn)) < 3.5;
		if (Math.abs(at.x) > 4 && !by_truck) out.push(draw_piece(SPHERE, at, vec3(size, 0.55 * size, 0.8 * size), quat_from_yaw(turn), ROCK_GREY));
	}
	return out;
}

// The work truck, much simplified from WorkTruckArt.roc: a white cab and
// bed in the company's colours, its emblem on the door, a ladder rack.
function backdrop_truck() {
	var dark = rgb(0.06, 0.06, 0.06);
	var glass = rgb(0.05, 0.07, 0.1);
	var parts = [
		draw_block(vec3(0, 0.6, 0), vec3(1.9, 0.3, 5.0), dark),
		draw_block(vec3(0, 1.3, 1.45), vec3(1.9, 1.1, 1.9), COMPANY_WHITE),
		draw_block(vec3(0, 1.0, -1.1), vec3(1.9, 0.6, 2.9), COMPANY_WHITE),
		draw_block(vec3(0, 1.0, 1.45), vec3(1.93, 0.14, 1.93), COMPANY_RED),
		draw_block(vec3(0, 1.0, -1.1), vec3(1.93, 0.14, 2.93), COMPANY_RED),
		draw_block(vec3(0, 1.55, 2.41), vec3(1.6, 0.5, 0.02), glass),
		room_lamp_glow(CUBE, vec3(0.7, 0.95, 2.42), vec3(0.25, 0.12, 0.02), quat_identity(), rgb(1.2, 1.1, 0.8)),
		room_lamp_glow(CUBE, vec3(-0.7, 0.95, 2.42), vec3(0.25, 0.12, 0.02), quat_identity(), rgb(1.2, 1.1, 0.8)),
		draw_rod(CYLINDER, vec3(0.8, 2.0, -2.4), vec3(0.8, 2.0, 1.2), 0.06, BARE_STEEL),
		draw_rod(CYLINDER, vec3(-0.8, 2.0, -2.4), vec3(-0.8, 2.0, 1.2), 0.06, BARE_STEEL),
	];
	var wheels = [];
	for (var i = 0; i < 4; i++) wheels.push(backdrop_truck_wheel(i));
	var door = draws_placed(vec3(0.97, 1.3, 1.45), quat_from_yaw(1.5707964), camp_emblem_draws(0.6));
	var other_door = draws_placed(vec3(-0.97, 1.3, 1.45), quat_from_yaw(-1.5707964), camp_emblem_draws(0.6));
	return room_figure(CAMP_TRUCK_AT, CAMP_TRUCK_FACING, join([parts, wheels, door, other_door]));
}
function backdrop_truck_wheel(i) {
	var side = i % 2 === 0 ? 1 : -1;
	var along = i < 2 ? 1.6 : -1.6;
	return draw_piece(CYLINDER, vec3(0.85 * side, 0.4, along), vec3(0.8, 0.32, 0.8), quat_from_axis_angle(Z_AXIS, 1.5707964), rgb(0.03, 0.03, 0.03));
}

var BACKDROP = join([backdrop_trees(), backdrop_rocks(), backdrop_truck()]);

// ── The camera (ours): a slow drift round the near side of the fire ──
//
// It swings to and fro over the side the crew faces, nearer and farther,
// higher and lower, on three periods that never line up; it keeps to the
// road's side of the fire, clear of the truck.

var FIELD_OF_VIEW = 0.9;
var NEAR = 0.1;

function camera_at(t, width, height) {
	var swing = 0.25 + 0.6 * math_sin(6.2831853 * t / 50);
	var reach = 6.4 + 1.1 * math_sin(6.2831853 * t / 37 + 0.7);
	var rise = 1.8 + 0.5 * math_sin(6.2831853 * t / 29 + 1.9);
	var aim = vec3(CAMP_HEARTH.x - 0.1, 0.85, CAMP_HEARTH.z - 0.7);
	var eye = vec3(aim.x + reach * math_sin(swing), rise, aim.z + reach * math_cos(swing));
	var forward = vec3_normalize(vec3_sub(aim, eye));
	var right = vec3_normalize(vec3_cross(forward, UP_AXIS));
	var up = vec3_cross(right, forward);
	return {
		eye: eye, forward: forward, right: right, up: up,
		width: width, height: height,
		focal: 0.5 * height / math_tan(FIELD_OF_VIEW / 2),
	};
}

// A world point in the camera's frame: x right, y up, z ahead.
function camera_view(cam, p) {
	var d = vec3_sub(p, cam.eye);
	return vec3(vec3_dot(d, cam.right), vec3_dot(d, cam.up), vec3_dot(d, cam.forward));
}

// ── Light: the dusk's sky light, the firelight, a haze with distance ──

var DUSK_SKY = rgb(0.13, 0.12, 0.21);
var HAZE = rgb(0.05, 0.04, 0.07);
var EXPOSURE = 1.3;

function light_at(t) {
	var fire = campfire_state(t);
	return { pos: OVER_FIRE, colour: room_scale(FIRELIGHT, fire.heat), reach: LIGHT_REACH };
}

// The linear colour of a surface of `tint` facing `n` at `p`, plus `glow`.
function shade(tint, glow, n, p, light, eye) {
	var sky = 0.55 + 0.45 * n.y;
	var to_light = vec3_sub(light.pos, p);
	var d = vec3_length(to_light);
	var facing = d > 0 ? Math.max(0, vec3_dot(n, vec3_scale(to_light, 1 / d))) : 0;
	var fall = facing * (1 - smoothstep(d / light.reach)) / (1 + 1.4 * d * d);
	var c = rgb(
		tint.r * (DUSK_SKY.r * sky + light.colour.r * fall) + glow.r,
		tint.g * (DUSK_SKY.g * sky + light.colour.g * fall) + glow.g,
		tint.b * (DUSK_SKY.b * sky + light.colour.b * fall) + glow.b);
	var haze = 1 - math_exp(-vec3_length(vec3_sub(p, eye)) / 45);
	return rgb(c.r + (HAZE.r - c.r) * haze, c.g + (HAZE.g - c.g) * haze, c.b + (HAZE.b - c.b) * haze);
}

// A linear channel to a 0..255 screen value: exposure, a soft shoulder, gamma.
function tone(c) {
	var v = math_pow(1 - math_exp(-Math.max(0, c) * EXPOSURE), 1 / 2.2);
	return Math.round(255 * v);
}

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
	face.push(0.5 * math_cos(lat) * math_cos(lon));
	face.push(0.5 * math_sin(lat));
	face.push(0.5 * math_cos(lat) * math_sin(lon));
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
		cap_bottom.push(x0);
		cap_bottom.push(-0.5);
		cap_bottom.push(z0);
		if (top > 0) { cap_top.push(x0 * top); cap_top.push(0.5); cap_top.push(z0 * top); }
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

var MESHES = [mesh_faces(mesh_cube()), mesh_faces(mesh_sphere(8, 4)), mesh_faces(mesh_cylinder(10, 1)), mesh_faces(mesh_cylinder(8, 0))];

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
		if (az >= NEAR) { out.push(view[3 * i]); out.push(view[3 * i + 1]); out.push(az); }
		if ((az >= NEAR) !== (bz >= NEAR)) {
			var s = (NEAR - az) / (bz - az);
			out.push(view[3 * i] + (view[3 * j] - view[3 * i]) * s);
			out.push(view[3 * i + 1] + (view[3 * j + 1] - view[3 * i + 1]) * s);
			out.push(NEAR);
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
		pts.push(sx);
		pts.push(sy);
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

// A Rocco particle is a soft round sprite; ours is a hard-edged octagon, so
// an over-blended one (the smoke) is painted at this share of its alpha.
var SPRITE_SOFTEN = 0.5;

// A particle as an octagon facing the eye.
function emit_particle(cam, p, out) {
	var v = camera_view(cam, p.pos);
	if (v.z < NEAR) return;
	var cx = cam.width / 2 + v.x * cam.focal / v.z;
	var cy = cam.height / 2 - v.y * cam.focal / v.z;
	var radius = Math.max(0.8, 0.5 * p.size * cam.focal / v.z);
	if (cx < -radius || cx > cam.width + radius || cy < -radius || cy > cam.height + radius) return;
	var pts = [];
	for (var k = 0; k < 8; k++) {
		var a = Math.PI * k / 4;
		pts.push(cx + radius * math_cos(a));
		pts.push(cy + radius * math_sin(a));
	}
	out.push({ pts: pts, r: tone(p.r), g: tone(p.g), b: tone(p.b), a: Math.max(0, Math.min(1, p.a * (p.blend === BLEND_ADD ? 1 : SPRITE_SOFTEN))), add: p.blend === BLEND_ADD ? 1 : 0, layer: LAYER_SCENE, depth: v.z });
}

// ── The sky, the stars, the ground and the road ──

// The dusk sky's colour (0..255) `down` of the way from the zenith to the
// horizon: night blue overhead, through violet, to the afterglow.
var SKY_KEYS = [[4, 6, 18], [12, 14, 36], [30, 24, 56], [70, 40, 60], [118, 62, 52]];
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

function emit_stars(cam, out) {
	for (var i = 0; i < 70; i++) {
		var turn = 6.2831853 * campfire_art_hash(i + 101.5);
		var height = 0.12 + 1.3 * campfire_art_hash(i + 201.5);
		var dir = vec3(math_cos(height) * math_sin(turn), math_sin(height), math_cos(height) * math_cos(turn));
		var v = camera_view(cam, vec3_add(cam.eye, vec3_scale(dir, 900)));
		if (v.z < NEAR) continue;
		var sx = cam.width / 2 + v.x * cam.focal / v.z;
		var sy = cam.height / 2 - v.y * cam.focal / v.z;
		if (sx < 0 || sx > cam.width || sy < 0 || sy > cam.height) continue;
		var bright = 120 + Math.round(120 * campfire_art_hash(i + 301.5));
		var s = 0.6 + 0.7 * campfire_art_hash(i + 401.5);
		out.push({ pts: [sx - s, sy, sx, sy - s, sx + s, sy, sx, sy + s], r: bright, g: bright, b: bright + 10 > 255 ? 255 : bright + 10, a: 1, add: 0, layer: LAYER_STARS, depth: 0 });
	}
}

var GROUND_RINGS = [0, 2.2, 3.5, 5, 7, 9.5, 13, 17, 23, 32, 45, 70, 120, 400];
var GROUND_SECTORS = 24;
var GRASS = rgb(0.1, 0.11, 0.05);

function emit_ground(cam, light, out) {
	for (var ring = 0; ring < GROUND_RINGS.length - 1; ring++) {
		var r0 = GROUND_RINGS[ring];
		var r1 = GROUND_RINGS[ring + 1];
		for (var s = 0; s < GROUND_SECTORS; s++) {
			var b0 = 6.2831853 * s / GROUND_SECTORS;
			var b1 = 6.2831853 * (s + 1) / GROUND_SECTORS;
			var world = [
				CAMP_HEARTH.x + r0 * math_cos(b0), 0, CAMP_HEARTH.z + r0 * math_sin(b0),
				CAMP_HEARTH.x + r1 * math_cos(b0), 0, CAMP_HEARTH.z + r1 * math_sin(b0),
				CAMP_HEARTH.x + r1 * math_cos(b1), 0, CAMP_HEARTH.z + r1 * math_sin(b1),
			];
			if (r0 > 0) { world.push(CAMP_HEARTH.x + r0 * math_cos(b1)); world.push(0); world.push(CAMP_HEARTH.z + r0 * math_sin(b1)); }
			var mid = (r0 + r1) / 2;
			var bm = (b0 + b1) / 2;
			var c = vec3(CAMP_HEARTH.x + mid * math_cos(bm), 0, CAMP_HEARTH.z + mid * math_sin(bm));
			var vary = 0.8 + 0.4 * campfire_art_hash(ring * 31 + s + 0.5);
			emit_polygon(cam, world, shade(room_scale(GRASS, vary), BLACK, UP_AXIS, c, light, cam.eye), 1, 0, LAYER_GROUND, out);
		}
	}
}

var ROAD_DUST = rgb(0.17, 0.15, 0.12);

function emit_road(cam, light, out) {
	for (var k = -20; k < 20; k++) {
		var z0 = CAMP_HEARTH.z + 6 * k;
		var z1 = z0 + 6;
		var world = [-3, 0, z0, 3, 0, z0, 3, 0, z1, -3, 0, z1];
		emit_polygon(cam, world, shade(ROAD_DUST, BLACK, UP_AXIS, vec3(0, 0, (z0 + z1) / 2), light, cam.eye), 1, 0, LAYER_ROAD, out);
	}
}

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

// ── The frame ──

// The scene's draws at `seconds`, for an eye at `eye`: the hearth, the
// crew and the backdrop.
function scene_draws(seconds, eye) {
	var fire = campfire_state(seconds);
	return join([campfire_art_hearth(fire.heat, fire.shifted), crew_figures(seconds, eye), BACKDROP]);
}

// The polygons to paint at `t` seconds on a `width` by `height` screen, in
// painter's order.
function frame(t, width, height) {
	var cam = camera_at(t, width, height);
	var light = light_at(t);
	var out = [];
	emit_sky(cam, out);
	emit_stars(cam, out);
	emit_ground(cam, light, out);
	emit_road(cam, light, out);
	var draws = scene_draws(t, cam.eye);
	for (var d = 0; d < draws.length; d++) emit_draw(cam, draws[d], light, out);
	var particles = particles_at(t);
	for (var p = 0; p < particles.length; p++) emit_particle(cam, particles[p], out);
	return painter_sort(out);
}
