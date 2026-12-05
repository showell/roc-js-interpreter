// Ownership's free when a site runs again (wasm/roc/LowerOwned.roc's rule O2): a
// literal made in a loop whose passes PassReset.roc doesn't prove frees the
// value it made before, just ahead of making the next, when no live slot
// and no stack place may still hold it. Each loop pushes a number into an
// array made before it, so no pass hands its heap back. Each function pairs
// a value still held (kept) with a near miss that is freed; a free that was
// wrong would let the next blocks land on a value still read, and a sum
// would differ from node's.

// The sum of an array's items, each weighted by its place.
function weighed(a) {
  let t = 0;
  for (let i = 0; i < a.length; i++) t = t + a[i] * (i + 1);
  return t;
}

function sumPair(p) {
  return p.left + p.right * 3;
}

// `prev = cur; cur = [...]`: the earlier value lives on in `prev`, so it is
// kept; the scratch beside it is freed each pass.
function chained(n) {
  const sums = [];
  let prev = [0, 0];
  let cur = [0, 0];
  for (let i = 0; i < n; i++) {
    prev = cur;
    cur = [i, i * 2];
    const scratch = [i, i, i];
    sums.push(weighed(prev) + weighed(cur) + weighed(scratch));
  }
  return weighed(sums) + weighed(prev);
}

// Pushed into an array made before the loop: it escapes and is kept; the
// scratch object is freed.
function gathered(n) {
  const all = [];
  const sums = [];
  for (let i = 0; i < n; i++) {
    const row = [i, i + 1];
    all.push(row);
    const p = { left: i, right: i + 2 };
    sums.push(sumPair(p));
  }
  let t = weighed(sums);
  for (const r of all) t = t + weighed(r);
  return t;
}

// Read after a `break`: the last value made is read past the loop.
function broken(n) {
  const sums = [];
  let last = [0];
  for (let i = 0; i < 1000; i++) {
    last = [i, i * 3, i * 5];
    sums.push(weighed(last));
    if (i >= n) break;
  }
  return weighed(sums) + weighed(last);
}

// `continue` past the read on some passes, the value read on later ones.
function skipping(n) {
  const sums = [];
  let held = [7];
  for (let i = 0; i < n; i++) {
    const a = [i, i + 4];
    if (i % 3 === 0) {
      held = a;
      continue;
    }
    sums.push(weighed(a) + weighed(held));
  }
  return weighed(sums) + weighed(held);
}

// Nested loops: the inner site's last value is read by the outer loop.
function nested(n) {
  const sums = [];
  for (let i = 0; i < n; i++) {
    let inner = [0];
    for (let j = 0; j < 5; j++) {
      inner = [i, j, i + j];
      sums.push(j);
    }
    sums.push(weighed(inner));
  }
  return weighed(sums);
}

// Blocks of the sizes the frees hand back, made between the calls.
function churn(n) {
  const a = [n, n, n];
  const p = { left: n, right: n };
  return a[2] + sumPair(p);
}

let total = 0;
for (let i = 0; i < 40; i++) {
  total = total + chained(i) + gathered(i) + broken(i % 9) + skipping(i) + nested(i % 6) + churn(i);
}
console.log(chained(50), gathered(50), broken(20), skipping(50), nested(7));
console.log(total);
