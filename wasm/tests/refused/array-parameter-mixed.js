// refused: `first`'s parameters have no type: type each (`n: number`, or the type it holds)
function first(x) {
  return 1;
}
console.log(first(1) + first([2]));
