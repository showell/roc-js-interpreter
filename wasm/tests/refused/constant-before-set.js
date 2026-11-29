// refused: `f` reads `K`, which is declared at line 6; JavaScript throws if it's read before then: move the declaration above this call
function f() {
  return K;
}
console.log(f());
const K = 1;
