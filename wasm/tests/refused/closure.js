// refused: refused: `count` has no type kava proves: type it (`count: number`, or the type it holds) (line 2, column 5)
let count = 0;
function bump() {
  count += 1;
  return count;
}
console.log(bump());
