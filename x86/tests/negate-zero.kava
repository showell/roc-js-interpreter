// Unary `-` of a number that may be 0 is -0 in JavaScript, and js-x86's
// integer negation (x86/roc/Lowering.roc, `negated_integer`) declines
// there: no kava trap makes it 0, so a double holds it.
function neg(x) {
  return -x;
}
let a = 0;
for (let i = 0; i < 3; i++) {
  console.log(-i, 1 / -i, neg(i), 1 / neg(i), -(i + 1));
}
console.log(-a, 1 / -a, [-1, 2, -3], [2, -0]);
