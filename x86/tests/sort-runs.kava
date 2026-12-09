// From 64 items on, V8's first step is the longest run from the start
// over the whole array (CountAndMakeRun, array-sort.tq): a sorted array,
// one of equal items, and a strictly descending one are each one run, so
// a logging comparator sees V8's calls, one fewer than the count. Past the
// run's end the calls here are not V8's, so other inputs print only
// their order.
function logged(label, items) {
  const log = [];
  const out = items.sort((a, b) => {
    log.push(a + ":" + b);
    return a - b;
  });
  console.log(label, items.length, log.length, log.slice(0, 4).join(" "), log.slice(-2, log.length).join(" "));
  console.log(out.slice(0, 5).join(","), out.slice(-3, out.length).join(","));
}
for (const n of [64, 100]) {
  const up = [];
  const down = [];
  const same = [];
  for (let i = 0; i < n; i++) {
    up.push(i);
    down.push(n - i);
    same.push(7);
  }
  logged("up", up);
  logged("down", down);
  logged("same", same);
}
// A run that ends short of the end: the order is node's.
let x = 7;
const mixed = [];
for (let i = 0; i < 80; i++) {
  mixed.push(i < 40 ? i : (x = (x * 31 + 11) % 101));
}
console.log(mixed.sort((a, b) => a - b).join(","));
// Equal keys keep their order: stable, as V8's sort is.
const pairs = [];
for (let i = 0; i < 70; i++) pairs.push({ k: (i * 7) % 5, i });
console.log(pairs.sort((a, b) => a.k - b.k).map((p) => p.i).join(","));
