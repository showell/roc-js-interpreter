// Products made before their loop (wasm/roc/LowerLoops.roc,
// `invariant_products`) at the edge of their range: 2^53 - 1 and its
// negative fit and print, beside wasm/tests/traps/hoisted-product.kava,
// where one past it traps at the `*`. A loop that runs no pass never tests
// its product.
function at(a, b, n) {
  let sum = 0;
  for (let i = 0; i < n; i++) sum = sum + a * b;
  return sum;
}
console.log(at(9007199254740991, 1, 1));
console.log(at(-9007199254740991, 1, 1));
console.log(at(4503599627370495, 2, 1));
console.log(at(9007199254740991, 9007199254740991, 0));
console.log(at(3, 4, 5));
