// refused: `n` has no type kava proves: type it (`n: number`, or the type it holds)
let n = 1;
function f() {
  return n;
}
console.log(f());
n = 2;
console.log(f());
