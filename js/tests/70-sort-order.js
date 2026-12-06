// A comparator's calls in V8's order and orientation: under 64 items V8
// sorts as one run (CountAndMakeRun, then BinaryInsertionSort), and a
// logging comparator sees each call; from 64 items on the sort here is a
// merge sort that calls (later, earlier) as V8 does, so a comparator with
// one answer for every pair still sorts as node's does.
function made(n) {
  const out = [];
  let x = 7;
  for (let i = 0; i < n; i++) {
    x = (x * 31 + 11) % 101;
    out.push(x);
  }
  return out;
}
for (const n of [5, 63, 64, 100]) {
  console.log(n, "true", made(n).sort(() => true).join(","));
  console.log(n, "1", made(n).sort(() => 1).join(","));
  console.log(n, "-1", made(n).sort(() => -1).join(","));
  console.log(n, "0", made(n).sort(() => 0).join(","));
}
for (const n of [2, 5, 63]) {
  const log = [];
  const sorted = made(n).sort((a, b) => {
    log.push(a + ":" + b);
    return a - b;
  });
  console.log(n, log.length, log.join(" "));
  console.log(sorted.join(","));
}
// Already sorted, and in reverse: one run each.
const calls = [];
[1, 2, 3, 4].sort((a, b) => { calls.push(a + ":" + b); return a - b; });
[4, 3, 2, 1].sort((a, b) => { calls.push(a + ":" + b); return a - b; });
console.log(calls.join(" "));
// `undefined` items go last and are never compared.
const seen = [];
const holes = [3, undefined, 1, undefined, 2].sort((a, b) => { seen.push(a + ":" + b); return a - b; });
console.log(holes, seen.join(" "));
