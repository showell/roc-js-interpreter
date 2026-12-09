// rocco.js: a frame's 3D math from Rocco (Braeden Foster's rocco-engine,
// packages/linalg/), in doubles, run ROUNDS times. Each routine below is
// one of Rocco's, carried line for line from Vec3.roc, Quat.roc and
// Pose.roc, a record a plain object and F32 a number (a double); the name
// says the file and the function (vec3Add is Vec3.add). quatNormalize is
// the one routine that isn't Rocco's: Rocco has no quaternion normalise, so
// it is Vec3.normalize's shape over four components. benchmark_races/rocco/README.md
// lists every difference from Rocco and between the three contestants.
//
// The scene: NODES poses in a binary tree (node i's parent is node
// (i - 1) / 2, rounded down), each a local position and rotation, and
// POINTS points, point j in node j % NODES's space. A round turns each
// node's local rotation by its own small spin and normalises it, composes
// every node's world pose from its parent's, takes `between` from each
// node's position's direction to its turned axis, and moves every point to
// the world. The checksum is the sum of every between's four components
// and every world point's three, times a million, truncated. Every
// operation is + - * / and Math.sqrt, which IEEE rounds the same way in
// all three contestants, so all three print the same checksum.
//
// Shaped for js-x86 within the races' rules (benchmark_races/fib/README.md): the scene
// is made in `main` and passed down, since js-x86 keeps a top-level
// variable a function reads in a cell of unknown kind.

const ROUNDS = 60000; // about 55 s compiled; benchmark_races/run_rocco_race.shale's rounds= writes a copy with another
const NODES = 63;
const POINTS = 1000;

// The Park-Miller generator: every product is below 2^46, so exact.
const MODULUS = 2147483647;

function nextSeed(seed) {
  return (seed * 16807) % MODULUS;
}

// A seed as a number from -1 up to 1.
function unitOf(seed) {
  return seed / 1073741823.5 - 1;
}

// ── Vec3.roc ──────────────────────────────────────────────────────────────

function vec3Add(a, b) {
  return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
}

function vec3Scale(v, s) {
  return { x: v.x * s, y: v.y * s, z: v.z * s };
}

function vec3Dot(a, b) {
  return a.x * b.x + a.y * b.y + a.z * b.z;
}

function vec3Cross(a, b) {
  return {
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x,
  };
}

function vec3Length(v) {
  return Math.sqrt(vec3Dot(v, v));
}

function vec3Normalize(v) {
  const len = vec3Length(v);
  if (len === 0) {
    return { x: 0, y: 0, z: 0 };
  } else {
    return vec3Scale(v, 1 / len);
  }
}

// ── Quat.roc ──────────────────────────────────────────────────────────────

function quatMul(a, b) {
  return {
    x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
    y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
    z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
    w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
  };
}

function quatBetween(a, b) {
  const w = 1 + vec3Dot(a, b);
  if (w < 0.000001) {
    const side = Math.abs(a.x) < 0.9 ? { x: 1, y: 0, z: 0 } : { x: 0, y: 0, z: 1 };
    const axis = vec3Normalize(vec3Cross(a, side));
    return { x: axis.x, y: axis.y, z: axis.z, w: 0 };
  } else {
    const c = vec3Cross(a, b);
    const n = Math.sqrt(c.x * c.x + c.y * c.y + c.z * c.z + w * w);
    return { x: c.x / n, y: c.y / n, z: c.z / n, w: w / n };
  }
}

function quatRotate(v, q) {
  const u = { x: q.x, y: q.y, z: q.z };
  const t = vec3Scale(vec3Cross(u, v), 2);
  return vec3Add(v, vec3Add(vec3Scale(t, q.w), vec3Cross(u, t)));
}

// Not Rocco's: Vec3.normalize's shape over a quaternion's four components.
function quatNormalize(q) {
  const len = Math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
  if (len === 0) {
    return { x: 0, y: 0, z: 0, w: 1 };
  } else {
    return { x: q.x / len, y: q.y / len, z: q.z / len, w: q.w / len };
  }
}

// ── Pose.roc ──────────────────────────────────────────────────────────────

function poseCompose(parent, local) {
  return {
    pos: vec3Add(parent.pos, quatRotate(local.pos, parent.rot)),
    rot: quatMul(parent.rot, local.rot),
  };
}

// ── The scene ─────────────────────────────────────────────────────────────

// The scene and the seed after it: three lists of NODES (local poses,
// spins, axes) and one of POINTS.
function scene() {
  let seed = 20261128;
  const locals = [];
  const spins = [];
  const axes = [];
  const points = [];
  const v = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
  for (let i = 0; i < NODES; i++) {
    for (let k = 0; k < 15; k++) {
      seed = nextSeed(seed);
      v[k] = unitOf(seed);
    }
    const pos = { x: v[0], y: v[1], z: v[2] };
    const from = vec3Normalize({ x: v[3], y: v[4], z: v[5] });
    const to = vec3Normalize({ x: v[6], y: v[7], z: v[8] });
    locals.push({ pos: pos, rot: quatBetween(from, to) });
    const nudge = vec3Scale({ x: v[9], y: v[10], z: v[11] }, 0.05);
    const nudged = vec3Normalize(vec3Add(to, nudge));
    spins.push(quatBetween(to, nudged));
    axes.push(vec3Normalize({ x: v[12], y: v[13], z: v[14] }));
  }
  for (let j = 0; j < POINTS; j++) {
    for (let k = 0; k < 3; k++) {
      seed = nextSeed(seed);
      v[k] = unitOf(seed);
    }
    points.push({ x: v[0], y: v[1], z: v[2] });
  }
  return { locals: locals, spins: spins, axes: axes, points: points };
}

// One frame: the locals turned, the world poses composed, and what the
// round adds to the checksum.
function frame(locals, spins, axes, points, worlds) {
  let sum = 0;
  for (let i = 0; i < NODES; i++) {
    const local = locals[i];
    locals[i] = { pos: local.pos, rot: quatNormalize(quatMul(local.rot, spins[i])) };
  }
  worlds[0] = locals[0];
  for (let i = 1; i < NODES; i++) {
    worlds[i] = poseCompose(worlds[Math.floor((i - 1) / 2)], locals[i]);
  }
  for (let i = 0; i < NODES; i++) {
    const world = worlds[i];
    const b = quatBetween(vec3Normalize(world.pos), quatRotate(axes[i], world.rot));
    sum = sum + b.x + b.y + b.z + b.w;
  }
  for (let j = 0; j < POINTS; j++) {
    const world = worlds[j % NODES];
    const p = vec3Add(world.pos, quatRotate(points[j], world.rot));
    sum = sum + p.x + p.y + p.z;
  }
  return sum;
}

function main() {
  const s = scene();
  const worlds = [];
  for (let i = 0; i < NODES; i++) worlds.push(s.locals[i]);
  let sum = 0;
  for (let r = 0; r < ROUNDS; r++) {
    sum = sum + frame(s.locals, s.spins, s.axes, s.points, worlds);
  }
  console.log(ROUNDS + " rounds of " + NODES + " nodes and " + POINTS + " points");
  console.log("checksum " + Math.trunc(sum * 1000000));
}

main();
