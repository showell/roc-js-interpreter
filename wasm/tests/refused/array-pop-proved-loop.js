// refused: refused: the method `pop` of an array (code 0, instruction 12)
// A proved loop's store, `a[x]` with `x < n`, has no test of its own in
// js-to-wasm (`loop_hoisting`, `store_guarded`: wasm/roc/LowerHoisting.roc, LowerTraps.roc), which
// holds because no array shrinks there: every array method but `push` is
// refused, `pop` among them, and kava refuses every `length` write. Were
// `pop` compiled, this store would run past the end (the array-span port is
// the proved store's near miss, held to node).
function shrink(a: i64[], n: i64): i64 {
  for (let x: i64 = 0; x < n; x++) {
    a[x] = 0;
    a.pop();
  }
  return a.length;
}
const a: i64[] = [1, 2, 3, 4];
console.log(shrink(a, 4));
