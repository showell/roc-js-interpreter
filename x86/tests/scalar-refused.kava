// The near misses of x86/tests/scalar-replaced.kava: object literals that
// x86/roc/ScalarSites.roc refuses, so each stays allocated, and each of
// whose refused uses would tell a placeholder from the object. Every line
// must be node's.

// A key the literal doesn't write: undefined.
function unwritten(n) {
  const p = { x: n };
  return [p.y === undefined, p.y];
}
console.log(unwritten(1));

// A key added after the literal.
function added(n) {
  const p = { x: n };
  p.w = 1;
  return p.x + p.w;
}
console.log(added(2));

// Read by an index.
function indexed(n) {
  const p = { x: n };
  p["x"]++;
  return p["x"];
}
console.log(indexed(3));

// Asked which object it is.
function identity(n) {
  const p = { x: n };
  const q = p;
  return [q === p, p !== q];
}
console.log(identity(4));

// Tested itself: a condition, a conditional, `!`, `typeof`, `??`, `?.`, `||`.
function tests(n, c) {
  const p = { x: n };
  const a = p ? 1 : 2;
  const b = !p;
  const t = typeof p;
  const d = (p ?? 0).x;
  const e = p?.x;
  const f = (p || c).x;
  if (p) return [a, b, t, d, e, f];
  return [];
}
console.log(tests(5, null));

// Tested by a skip whose answer is dropped: the object is truthy, so
// `bump` is never called (a placeholder `undefined` would call it).
let calls = 0;
function bump() {
  calls = calls + 1;
  return 0;
}
function skipped(n) {
  const p = { x: n };
  p || bump();
  return [p.x, calls];
}
console.log(skipped(12));

// A spread of it.
function spread(n) {
  const p = { x: n };
  const q = { ...p, y: 1 };
  return q.x + q.y;
}
console.log(spread(6));

// A field holding another literal: the inner one is stored, the outer kept.
function nested(n) {
  const p = { inner: { x: n } };
  return p.inner.x;
}
console.log(nested(7));

// Pushed: it escapes.
function pushed(n) {
  const out = [];
  const p = { x: n };
  out.push(p);
  return out[0] === p;
}
console.log(pushed(8));

// Its last object still read after it is made again (merged).
function made_again(n) {
  let s = 0;
  let q = { x: -1 };
  for (let i = 0; i < n; i++) {
    const p = { x: i };
    if (i > 0) s += q.x;
    q = p;
  }
  return s;
}
console.log(made_again(5));

// A method call on a field holding a function (a receiver is handed to it).
function method(n) {
  const p = { n, f: (v) => v * 2 };
  return p.f(p.n);
}
console.log(method(9));

// Read in a closure made in its own scope: its variable is a cell.
function same_scope(n) {
  const p = { x: n };
  const g = () => p.x;
  return g();
}
console.log(same_scope(10));

// In a function with a `try`: left as it is.
function trying(n) {
  try {
    const p = { x: n };
    return p.x;
  } catch (e) {
    return -1;
  }
}
console.log(trying(11));
