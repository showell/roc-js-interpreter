// refused: the function written at line 9, column 21, instruction 11: a call with 1 argument to 2 parameters
// A refusal inside a function with no name names it by where it is
// written, its line and column, as inline-arity-fewer.js's named `fewer`
// names it by its name (its near miss): not `the function ``.
function pair(a, b) {
  return b === undefined ? a : a + b;
}

console.log([5].map((k) => {
  let t = 0;
  for (let i = 0; i < k; i = i + 1) {
    t = t + pair(i);
  }
  return t;
}));
