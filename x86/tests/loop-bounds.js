// Bounds checks a loop's own condition proves (x86/README.md, "Loop
// invariants"): `i < a.length`, with `i` an integer of no negative value,
// proves `a[i]` in range until `a` or `i` is written or code runs that could
// shrink `a`. Held to node, with the near misses that keep the check: a pop
// partway through a trip, `<=`, and another array in the condition.

// The proved case: reads and writes of `a[i]`, under `i < a.length` and
// under `a.length > i`.
function proved(a) {
  let s = 0;
  for (let i = 0; i < a.length; i++) s = s + a[i];
  for (let i = 0; a.length > i; i++) a[i] = a[i] * 2;
  let t = 0;
  let i = 0;
  while (i < a.length) {
    t = t + a[i] * i;
    i = i + 1;
  }
  return [s, t, a];
}

// The array shrinks after the test, before the read: the last trips read
// past its end, `undefined` as node.
function popped() {
  const a = [1, 2, 3, 4, 5, 6];
  const out = [];
  for (let i = 0; i < a.length; i++) {
    a.pop();
    out.push(a[i]);
  }
  const b = [7, 8, 9, 10];
  const grown = [];
  for (let i = 0; i < b.length; i++) {
    if (b.length < 6) b.push(i);
    grown.push(b[i]);
  }
  return [out, a, grown];
}

// `<=` reads one past the end.
function through(a) {
  const out = [];
  for (let i = 0; i <= a.length; i++) out.push(a[i]);
  return out;
}

// Another array's length bounds the counter: the shorter one is read past
// its end.
function other(a, b) {
  const out = [];
  for (let i = 0; i < a.length; i++) out.push(b[i]);
  let s = 0;
  for (let i = 0; i < b.length; i++) s = s + a[i];
  return [out, s];
}

const big = [];
for (let i = 0; i < 100; i++) big.push((i * 7) % 100);
console.log(proved(big), proved([]), proved([0.5, -2.5, 3]));
console.log(popped());
console.log(through([3, 4, 5]), through([]));
console.log(other([1, 2, 3, 4], [10, 20]), other([5, 6], [1, 2]));
