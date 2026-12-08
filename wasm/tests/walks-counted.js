// Walks counted with an integer place (CountedWalks' `counted_places`,
// js-to-wasm's integer slots): over an `i64[]`'s words, numbers, booleans
// and strings, nested, with `continue` and `break`, over an array pushed
// to while it is walked, and a walk followed by a fractional `let`, which
// a later scope may put in the walk's hidden slot.
function walks(n) {
  const ws = [5, -3, 9007199254740991, 0];
  const ns = [0.5, -2.25, 3];
  const bs = [true, false, true];
  const ss = ["a", "bc", ""];
  let w = 0;
  for (const x of ws) {
    if (x === 0) continue;
    w = w + x % 1000;
  }
  let f = 0;
  for (const x of ns) f = f + x;
  let t = 0;
  for (const b of bs) if (b) t = t + 1;
  let s = "";
  for (const x of ss) s = s + x + "|";
  let pairs = 0;
  for (const a of ws) {
    for (const b of ws) {
      if (b === a) break;
      pairs = pairs + 1;
    }
  }
  const grow = [1, 2];
  let seen = 0;
  for (const g of grow) {
    if (grow.length < n) grow.push(g + 10);
    seen = seen + g;
  }
  return w + " " + f + " " + t + " " + s + " " + pairs + " " + seen + " " + grow.length;
}
function after() {
  const xs = [1, 2, 3];
  let sum = 0;
  for (const x of xs) sum = sum + x;
  let half = 0.5;
  for (let i = 0; i < sum; i++) half = half + 0.25;
  return half;
}
function main() {
  console.log(walks(6));
  console.log(after());
}
main();
