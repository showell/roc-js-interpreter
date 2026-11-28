// refused: a variable a closure captures
let count = 0;
function bump() {
  count += 1;
  return count;
}
console.log(bump());
