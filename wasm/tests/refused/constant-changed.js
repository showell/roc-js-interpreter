// refused: refused: `n` has no type kava proves: type it (`n: number`, or the type it holds) (line 2, column 5)
let n = 1;
function f() {
  return n;
}
console.log(f());
n = 2;
console.log(f());
