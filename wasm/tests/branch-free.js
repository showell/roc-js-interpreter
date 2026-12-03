// `if`s whose test is `&&` of reads with no effect and whose statement
// steps a counter, counted with no branch: an item of a `boolean[]` and a
// boolean local after a bound's test, comparisons and a `--`, an item alone,
// an `i32` counter, a test whose function call is inlined to reads, and a
// read past a bound's test (`k + 1 < xs.length`), whose jump stays; a counter
// stepped by 2 keeps its branch. A test false before a read past the end
// doesn't read it.
function bounded(xs, flag, n) {
  let count = 0;
  for (let k = 0; k < n; k++) {
    if (k < xs.length && xs[k] && flag) count++;
  }
  return count;
}
function between(lo, hi) {
  let left = 100;
  for (let k = 0; k < 10; k++) {
    if (lo <= k && k < hi && k !== 5) left--;
  }
  return left;
}
function trees(xs) {
  let n = 0;
  for (let k = 0; k < xs.length; k++) if (xs[k]) n++;
  return n;
}
function odd(k) {
  return k % 2 === 1;
}
function kept(xs) {
  let called = 0;
  let next = 0;
  let twice = 0;
  for (let k = 0; k < xs.length; k++) {
    if (xs[k] && odd(k)) called++;
    if (k + 1 < xs.length && xs[k + 1]) next++;
    if (xs[k]) twice += 2;
  }
  return called * 10000 + next * 100 + twice;
}
const xs = [true, false, true, true, false, true];
console.log(bounded(xs, true, 9), bounded(xs, false, 9), bounded(xs, true, 0));
console.log(between(2, 8), between(8, 2), between(0, 10));
console.log(trees(xs), trees([]));
console.log(kept(xs));
// An empty array, the last one made, read past its end only while the test
// is false: the branch-free read loads nothing of the array.
function guarded(xs, flag, from, n) {
  let count = 0;
  for (let k = from; k < from + n; k++) {
    if (flag && xs[k]) count++;
  }
  return count;
}
function positive(ys, flag, n) {
  let count = 0;
  for (let k = 0; k < n; k++) {
    if (flag && ys[k] > 0) count++;
  }
  return count;
}
const noNumbers = [];
console.log(positive(noNumbers, false, 5));
const last = [];
console.log(guarded(last, false, 0, 5), guarded(last, false, 3000000000, 5));
