// walk.js: sum_array's loop written with `for ... of`, as fourteen's `f`
// walks its places: the same array, the same sum, the walk in place of the
// index. walk.roc is its twin, a `for` over the list.
const SIZE = 1000;
const ROUNDS = 50000;

function main() {
  const a = [];
  for (let i = 0; i < SIZE; i++) a.push((i * 7) % 1000);
  let s = 0;
  for (let r = 0; r < ROUNDS; r++) {
    for (const x of a) s = s + x;
  }
  console.log(s);
}

main();
