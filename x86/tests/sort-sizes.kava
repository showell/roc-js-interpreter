// The sorted order at 63, 64, 65 and 130 items, where the sort here stops
// taking V8's steps (most_short_sorted, 64): from 64 items on, past the
// first run, its merge sort calls the comparator in its own order, not
// V8's, but sorts as node does, stably: equal keys keep their order. Each
// array's first run ends short of its end, so the merge sort runs. The
// calls' count is not printed, since it is the sort's own.
function made(n, seed) {
  const out = [];
  let x = seed;
  for (let i = 0; i < n; i++) {
    x = (x * 31 + 11) % 101;
    out.push({ k: x % 7, i });
  }
  return out;
}
for (const n of [63, 64, 65, 130]) {
  for (const seed of [7, 50]) {
    const items = made(n, seed);
    const sorted = items.sort((a, b) => a.k - b.k);
    let stable = true;
    for (let j = 1; j < sorted.length; j++) {
      if (sorted[j - 1].k === sorted[j].k && sorted[j - 1].i > sorted[j].i) stable = false;
    }
    console.log(n, seed, stable, sorted.map((p) => p.k + "." + p.i).join(" "));
  }
  // Descending keys by a comparator that answers booleans, and numbers by
  // their texts with no comparator.
  const down = made(n, 3).sort((a, b) => a.k < b.k);
  console.log(n, down.map((p) => p.i).join(","));
  const texts = made(n, 9).map((p) => p.i * 3 + p.k);
  console.log(n, texts.sort((a, b) => (a < b ? -1 : a > b ? 1 : 0)).join(","));
}
