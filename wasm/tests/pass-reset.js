// Loops whose passes hand their heap back (wasm/roc/PassReset.roc), and
// loops that must not: had a reset been wrong, a later allocation would land
// on a block still read, and a number below would differ from node's.

// Each pass's array dies with it: reset, over many passes.
function safeSum(n) {
  let t = 0;
  for (let i = 0; i < n; i++) {
    const a = [i, i + 1, i + 2];
    t = t + a[0] + a[2];
  }
  return t;
}

// A reference kept out of the pass, read after the loop, then more made:
// no reset, and both print as made.
function keptOut(n) {
  let last = [0, 0];
  for (let i = 0; i < n; i++) {
    last = [i, i * 2];
    const junk = [i + 100, i + 200, i + 300];
    if (junk[0] < 0) return junk;
  }
  const after = [7, 8, 9];
  console.log(last[0], last[1], after[0], after[2]);
  return last;
}

// Each pass's array pushed onto an older array: no reset.
function outer(n) {
  const keep = [];
  for (let i = 0; i < n; i++) {
    const a = [i, i + 1];
    keep.push(a);
    const pad = [99, 98, 97];
    if (pad[0] < 0) keep.push(pad);
  }
  let s = 0;
  for (const a of keep) s = s + a[0] * 1000 + a[1];
  return s;
}

// A `return` from inside the loop, with its pass's array.
function found(n) {
  for (let i = 0; i < n; i++) {
    const a = [i, i * i];
    if (i === 3) return a;
    const pad = [1, 2, 3, 4];
    if (pad[0] < 0) return pad;
  }
  return [0, 0];
}

// Nested loops: the inner pass's blocks go, the outer pass's row stays.
function nested(n) {
  let t = 0;
  for (let i = 0; i < n; i++) {
    const row = [i, i + 1];
    for (let j = 0; j < n; j++) {
      const cell = [j, row[1]];
      t = t + cell[0] * cell[1];
    }
    t = t + row[0];
  }
  return t;
}

// A function that keeps its argument: no reset around its calls.
const kept = [[0, 0]];
function keepIt(a) {
  kept.push(a);
  return a.length;
}
function keeper(n) {
  let t = 0;
  for (let i = 0; i < n; i++) {
    t = t + keepIt([i, i + 10]);
    const pad = [5, 5, 5];
    t = t + pad[0];
  }
  let s = 0;
  for (const a of kept) s = s + a[1];
  return t + s;
}

// Strings: one built across passes (no reset), one made and dropped in
// each pass (reset).
function joined(n) {
  let s = "";
  for (let i = 0; i < n; i++) {
    const w = "w" + i;
    s = s + w + ",";
  }
  return s;
}
function lengths(n) {
  let t = 0;
  for (let i = 0; i < n; i++) {
    const w = "item" + i;
    t = t + w.length;
  }
  return t;
}

// A span loop the lowering tests once before it and lowers twice: both
// copies hand their pass's array back.
function spanSum(px, from, to) {
  let t = 0;
  for (let x = from; x < to; x++) {
    const pair = [px[x], 1];
    t = t + pair[0] + pair[1];
  }
  return t;
}

console.log(safeSum(20000));
const k = keptOut(500);
const k2 = [41, 42];
console.log(k[0], k[1], k2[1]);
console.log(outer(300));
const f = found(10);
const g = [5, 5, 5, 5];
console.log(f[0], f[1], g[0]);
console.log(nested(40));
console.log(keeper(200));
console.log(joined(12));
console.log(lengths(1000));
const px = [3, 1, 4, 1, 5, 9, 2, 6];
console.log(spanSum(px, 0, 8), spanSum(px, 2, 5));
