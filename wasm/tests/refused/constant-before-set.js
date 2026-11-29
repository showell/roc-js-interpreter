// refused: `K` has no type kava proves: type it (`K: number`, or the type it holds)
function f() {
  return K;
}
const K = 1;
console.log(f());
