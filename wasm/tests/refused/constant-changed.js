// refused: a variable a closure captures
let n = 1;
function f() {
  return n;
}
console.log(f());
n = 2;
console.log(f());
