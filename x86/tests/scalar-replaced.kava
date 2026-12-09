// Object literals x86/roc/ScalarSites.roc decides and ScalarReplacement.roc
// rewrites: each object made nowhere, its fields kept in slots of their
// own. Each function is one accepted case; x86/tests/scalar-refused.kava holds
// each one's near miss, which stays allocated. Every line must be node's.

// Read, set, stepped, `+=`, and moved through a plain variable.
function used(n) {
  const p = { x: n, y: 2 };
  const q = p;
  q.x = q.x + 1;
  p.y++;
  ++p.y;
  p.x--;
  p.x += 3;
  const old = p.y++;
  return [p.x, p.y, q.x, old];
}
console.log(used(1), used(-5));

// A string field joined onto (`+=` of a string, which x86 lowers: `++` of
// a string is refused at compile time, so a site with one falls back).
function joined(n) {
  const p = { s: "a", n };
  p.s += "b";
  p.s = p.s + n;
  return p.s;
}
console.log(joined(7));

// A field read as a test (the field's value is tested, never the object).
function tested(n) {
  const p = { on: n > 2, x: n };
  if (p.on) return p.x;
  return -p.x;
}
console.log(tested(1), tested(5));

// A value with jumps in it, and its order of side effects kept.
function branched(c, a, b) {
  const seen = [];
  const p = { x: c ? a : b, y: (a + b) * seen.push("y"), z: c && a };
  return [p.x, p.y, p.z, seen.length];
}
console.log(branched(true, 1, 2), branched(false, 1, 2));

// -0 kept: a field set from a product that is -0, and one set to 0 first.
function negative_zero(z) {
  const p = { x: z * -1, y: 0 };
  p.y = z * -1;
  return [1 / p.x, 1 / p.y, 1 / p.x === -Infinity];
}
console.log(negative_zero(0), negative_zero(2));

// A counter field stepped from 0, then given -0.
function counted(n) {
  const p = { k: 0 };
  for (let i = 0; i < n; i++) p.k++;
  const before = p.k;
  p.k = -0;
  return [before, 1 / p.k];
}
console.log(counted(3));

// A field holding an array: the array escapes (stored), the holder doesn't;
// the field holds the array itself.
function held(n) {
  const a = [n, n + 1];
  const p = { arr: a, n };
  return [p.arr === a, p.arr[1] + p.n];
}
console.log(held(4));

// A field holding an array and a string made at run time, read after many
// allocations (gcalways collects at each).
function kept_live(n) {
  const p = { arr: [n, 2 * n], s: "k" + n };
  let junk = 0;
  for (let i = 0; i < 50; i++) junk += [i, i + 1, i + 2].length + ("j" + i).length;
  return p.arr[0] + p.arr[1] + p.s.length + junk;
}
console.log(kept_live(3), kept_live(40));

// Made again in a loop, its last object dead by then.
function looped(n) {
  let s = 0;
  for (let i = 0; i < n; i++) {
    const p = { x: i, y: i * i };
    s += p.x + p.y;
  }
  return s;
}
console.log(looped(10));

// A function value in a field, read and called as a plain function (made
// outside, since a scope with a function literal in it boxes its variables).
function twice(v) {
  return 2 * v;
}
function functional(n) {
  const p = { f: twice, n };
  const g = p.f;
  return g(p.n);
}
console.log(functional(21));

// An inlined constructor's result read where it is made (rocco's shape).
function vadd(a, b) {
  return { x: a.x + b.x, y: a.y + b.y };
}
function summed(points) {
  let s = 0;
  for (let j = 0; j < points.length; j++) {
    const p = vadd(points[j], points[(j + 1) % points.length]);
    s = s + p.x + p.y;
  }
  return s;
}
console.log(summed([{ x: 1, y: 2 }, { x: 3, y: 4 }, { x: 5.5, y: -6 }]));

// A local literal inside a loop that Versioning places twice (an array of
// whole numbers read in a loop): guardsflip takes the side exits.
function versioned(st) {
  const a = st.a;
  let t = 0;
  let i = 0;
  while (i < a.length) {
    const p = { v: a[i], w: i };
    t = t + p.v * p.w;
    i = i + 1;
  }
  return t;
}
console.log(versioned({ a: [1, 2, 3, 4, 5] }), versioned({ a: [1, 2.5, 3] }));

// A closure made in another scope of the same function: the literal's
// scope has no function literal, so its variable is a plain slot.
function scoped(n) {
  let f = null;
  {
    f = () => n + 1;
  }
  let s = 0;
  for (let i = 0; i < 2; i++) {
    const p = { x: i + n };
    s += p.x;
  }
  return s + f();
}
console.log(scoped(5));
