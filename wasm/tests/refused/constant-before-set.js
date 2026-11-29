// refused: `K` has no type kava proves: type it (`K: number`, or the type it holds)
function f() {
  return K;
}
console.log(f());
const K = 1;
