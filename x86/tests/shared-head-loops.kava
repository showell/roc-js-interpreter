// An outer `for (;;)` whose back jump lands on the inner loop's head, the
// outer loop changing the array the inner one reads: the inner loop keeps
// no fact of it (x86/roc/LoopInvariants.roc's plan).
function f(xs, ys, n) {
  let cells = xs;
  let count = 0;
  let j = 0;
  let k = 0;
  for (;;) {
    while (j < n) {
      if (cells[j]) count = count + 1;
      j++;
    }
    cells = ys;
    j = 0;
    k++;
    if (k > 2) break;
  }
  return count;
}
console.log(f([true, true, true], [false, false, false], 3));
console.log(f([1, 2, 3], [0, 0, 0], 3));
