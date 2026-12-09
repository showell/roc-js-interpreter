// inlined: 6 sites, 113 instructions
// Inlining's constructors (x86/roc/Inlining.roc's header, "CONSTRUCTORS"):
// a leaf that reads properties and returns one object literal of known
// keys is inlined, inside a loop and outside one, and builds the object a
// call would have: the same keys in the same order, a new object each time
// (never one shared between sites or trips), its fields written later as
// any object's. Near misses stay calls: a leaf that only reads properties,
// two literals, a literal with an index key, a key twice, a branch, a
// literal that isn't what is returned. All give what node gives.
function add(a, b) {
  return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
}

function scale(v, s) {
  return { x: v.x * s, y: v.y * s, z: v.z * s };
}

function cross(a, b) {
  return {
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x,
  };
}

function pair(a, b) {
  return { first: a, second: b };
}

function dot(a, b) {
  return a.x * b.x + a.y * b.y + a.z * b.z;
}

function nested(a) {
  return { outer: a.x, inner: { y: a.y } };
}

function indexed(a) {
  return { 0: a.x, one: a.y };
}

function twice(a) {
  return { x: a.x, x: a.y };
}

function branchy(a) {
  return { x: a.x > 0 ? a.x : 0 - a.x };
}

function unreturned(a) {
  const o = { x: a.x };
  return o.x + 1;
}

// Outside a loop: a constructor's calls are inlined, within the caller's
// share; the rest stay calls.
function turn(v, u) {
  const t = scale(cross(u, v), 2);
  return add(v, add(scale(t, 3), cross(u, t)));
}

function main() {
  const u = { x: 1, y: -2, z: 3 };
  let v = { x: 1, y: 2, z: 3 };
  const seen = [];
  let sum = 0;
  for (let i = 0; i < 4; i++) {
    v = turn(v, u);
    const w = add(v, u);
    seen.push(w);
    sum = sum + dot(w, u);
  }
  console.log(v, sum);
  // A new object each trip: changing one leaves the others.
  seen[0].x = 99;
  console.log(seen[0] === seen[1], seen[0].x, seen[1].x, Object.keys(seen[2]));
  const p = pair(u, v);
  const q = pair(u, v);
  console.log(p === q, p.first === q.first, Object.keys(p));
  p.third = 3;
  console.log(p, q);
  console.log(nested(u), indexed(u), twice(u), branchy({ x: -4 }), unreturned(u));
  const k = scale({ x: 1, y: 1, z: 1 }, 3);
  k.w = 4;
  console.log(k, Object.keys(k), Object.values(add(k, k)));
}

main();
