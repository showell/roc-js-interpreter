// select.js: a conditional of two integers other than 1 and 0, chosen by
// a compare of two integers in a loop, N times: `i % 1000 === 999` is
// false 999 times in 1000, so a branch on it is predicted well. js-x86
// makes the conditional with no jump, a `cmov` (x86/roc/Lowering.roc,
// `integer_select`), whose cost a well-predicted branch wouldn't pay: the
// select's two loads and the `cmov`'s dependence on the compare. select.roc
// is its twin.
const N = 20000000;

function total(n) {
  let s = 0;
  for (let i = 0; i < n; i++) s += i % 1000 === 999 ? 7 : 3;
  return s;
}

console.log(total(N));
