// An `i64[]` laid out as words (ItemLayouts' `Words64`, where LaidOut.roc
// keeps the layout): literals, empty and not, read and stored at an index
// (inside, and at the length, which pushes), pushed past the record's room
// so its items move, its length, walked by `for ... of` and by a counted
// loop, passed to a function typed so and returned from one, and items at
// 2^53's edges and negative, which a word holds as it is. The arrays are
// `main`'s locals: a top-level `const` is a cell once the program has
// functions, which LaidOut keeps boxed.
function filled(n) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(i * i - 7);
  return out;
}
function total(xs) {
  let sum = 0;
  for (const x of xs) sum = sum + x;
  return sum;
}
function swapEnds(xs) {
  const last = xs.length - 1;
  const first = xs[0];
  xs[0] = xs[last];
  xs[last] = first;
}
function main() {
  const edges = [9007199254740991, -9007199254740991, 0, -1];
  console.log(edges[0], edges[1], edges[2], edges[3], edges.length);
  const grown = filled(40);
  console.log(grown.length, grown[0], grown[39], total(grown));
  swapEnds(grown);
  console.log(grown[0], grown[39]);
  grown[40] = 5;
  console.log(grown.length, grown[40]);
  let counted = 0;
  for (let i = 0; i < grown.length; i++) counted = counted + grown[i] % 7;
  console.log(counted);
  const small = [3, -4];
  small[1] = small[0] * 10;
  small.push(-2);
  console.log(small[0], small[1], small[2], small.length, total(small));
}
main();
