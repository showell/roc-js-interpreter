// Ownership's free at a return (wasm/roc/LowerOwned.roc's rule O1): an object or
// an array literal whose values the escape facts prove never leave the call
// that made it, made in no loop, is freed at each `return`, its items' or
// entries' own block with it. Each function below pairs a value that escapes
// (kept) with a near miss that is freed. After each call, `churn` makes
// blocks of the freed sizes, so a free that was wrong would put them over a
// kept value, and a sum would differ from node's.

const kept = [];

// The sum of an array's items, each weighted by its place.
function weighed(a) {
  let t = 0;
  for (let i = 0; i < a.length; i++) t = t + a[i] * (i + 1);
  return t;
}

// Blocks of the sizes the frees hand back: small and grown arrays, plain and
// grown objects.
function churn(n) {
  const a = [n, n, n];
  const b = [];
  for (let i = 0; i < 40; i++) b.push(n + i);
  const p = { left: n, right: n };
  const w = { k0: n, k1: n, k2: n, k3: n, k4: n, k5: n, k6: n, k7: n, k8: n, k9: n };
  return a[0] + weighed(b) + sumPair(p) + w.k9;
}

function sumPair(p) {
  return p.left + p.right * 3;
}

// Escapes by return; the scratch array beside it is freed.
function made(n) {
  const scratch = [n, n + 1, n + 2];
  const out = [weighed(scratch), n];
  return out;
}

// Returned on one branch only: it escapes on both, and the scratch is freed.
function maybe(n, flag) {
  const a = [n, n * 2];
  const scratch = [n * 5, n * 6];
  if (flag) return a;
  return [weighed(scratch)];
}

// Stored into a parameter's field: escapes; the scratch object is freed.
function fill(box, n) {
  const xs = [n, n + 1, n + 2];
  box.items = xs;
  const p = { left: n, right: n + 1 };
  box.count = box.count + 1;
  return sumPair(p);
}

// Stored into an older array's item and pushed into an older array: both
// escape; the scratch is freed.
function shelve(shelf, n) {
  const one = [n];
  const two = [n, n];
  shelf[0] = one;
  shelf.push(two);
  const scratch = [n, n, n, n];
  return weighed(scratch);
}

// A callee that keeps its argument (into a top-level array), and one that
// only reads it: the first literal escapes, the second is freed.
function keep(a) {
  kept.push(a);
  return a.length;
}
function look(a) {
  return a[0] + a[1];
}
function handed(n) {
  const a = [n, n + 7];
  const b = [n * 2, n + 9];
  return keep(a) + look(b);
}

// A `return` and a `break` inside a loop, the literal made before it: freed
// at each `return`; the one made in the loop is left.
function early(n) {
  const a = [n, n * 2];
  let t = 0;
  for (let i = 0; i < 100; i++) {
    const b = [i];
    t = t + b[0];
    if (i === n) return a[1] + t;
    if (i > 50) break;
  }
  return a[0] + t;
}

// Grown items and grown entries: each freed with its record.
function grown(n) {
  const a = [];
  for (let i = 0; i < 100; i++) a.push(i + n);
  const w = { k0: n, k1: n + 1, k2: n + 2, k3: n + 3, k4: n + 4, k5: n + 5, k6: n + 6, k7: n + 7, k8: n + 8, k9: n + 9 };
  return weighed(a) + w.k0 + w.k9 + a.length;
}

// Merged at a join with a parameter, then only read: a read hands it to
// nothing (Escapes.roc's `merged`), so it is freed at the return. The same
// join returned, or pushed into an older array, escapes for that reason.
function chosen(n, c, p) {
  const o = c ? { left: n, right: n + 1 } : p;
  return sumPair(o) + o.left;
}
function chosenOut(n, c, p) {
  const o = c ? { left: n, right: n + 2 } : p;
  return o;
}
function chosenStored(n, c, p, shelf) {
  const o = c ? { left: n, right: n + 3 } : p;
  shelf.push(o);
  return o.left;
}

// A recursion: each call's literal freed at its own return, below the
// caller's, which is still read after.
function depth(n) {
  const a = [n, n + 1, n + 2];
  if (n <= 0) return a[2];
  const below = depth(n - 1);
  const b = [below, n];
  return a[0] + a[1] + a[2] + b[0] + b[1];
}

let total = 0;
const outs = [];
for (let i = 0; i < 200; i++) {
  outs.push(made(i));
  total = total + churn(i);
}
let check = 0;
for (const o of outs) check = check + weighed(o);
console.log(check, total);

const flagged = [];
for (let i = 0; i < 100; i++) {
  flagged.push(maybe(i, i % 2 === 0));
  total = total + churn(i);
}
check = 0;
for (const o of flagged) check = check + weighed(o);
console.log(check);

const boxes = [];
for (let i = 0; i < 100; i++) {
  const box = { items: [], count: 0 };
  check = check + fill(box, i);
  boxes.push(box);
  total = total + churn(i);
}
for (const b of boxes) check = check + weighed(b.items) + b.count;
console.log(check);

const shelf = [[0]];
check = 0;
for (let i = 0; i < 100; i++) {
  check = check + shelve(shelf, i);
  total = total + churn(i);
}
for (const s of shelf) check = check + weighed(s);
console.log(check);

check = 0;
for (let i = 0; i < 100; i++) {
  check = check + handed(i);
  total = total + churn(i);
}
for (const k of kept) check = check + weighed(k);
console.log(check);

check = 0;
for (let i = 0; i < 120; i++) {
  check = check + early(i % 70);
  total = total + churn(i);
}
console.log(check);

check = 0;
for (let i = 0; i < 100; i++) {
  check = check + grown(i);
  total = total + churn(i);
}
console.log(check);

check = 0;
for (let i = 0; i < 30; i++) {
  check = check + depth(i);
  total = total + churn(i);
}
console.log(check, total);

const base = { left: 1, right: 2 };
const pairs = [];
check = 0;
for (let i = 0; i < 100; i++) {
  check = check + chosen(i, i % 2 === 0, base);
  pairs.push(chosenOut(i, i % 3 === 0, base));
  check = check + chosenStored(i, i % 2 === 1, base, pairs);
  total = total + churn(i);
}
for (const q of pairs) check = check + sumPair(q);
console.log(check, total);
