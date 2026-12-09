// Products of integers that wasm multiplies as i64 where nothing sees their
// -0 (wasm/roc/LowerOperators.roc, `integer_product`): a product added to or taken
// from a whole number, with -0's operands either way round, i32 products
// near 2^31 and i64 ones near 2^53; and products whose -0 is printed,
// which keep a double's, held to node.
function blend(s, d, keep) {
  return s + d * keep;
}
function less(s, d, keep) {
  return s - d * keep;
}
function wide(s, d, k) {
  return s + d * k;
}
const ds = [0, 1, -1, 255, -255, 46340, -46340];
let sum = 0;
for (const d of ds) {
  for (const k of ds) sum = sum + blend(127, d, k) + less(3, k, d);
}
console.log(sum, blend(0, -5, 0), blend(0, 0, -5), less(0, -5, 0), less(0, 0, -5));
console.log(blend(1, 46340, 46340), blend(-1, 46340, -46340), less(-1, 46340, 46340));
console.log(wide(118490766, 94906265, 94906265), wide(0, -94906265, 94906265), wide(-5, 0, -3));
console.log(-5 * 0, 0 * -5, 5 * 0);
let z = 0;
for (let i = -3; i < 0; i++) z = i * 0;
console.log(z, z + 0);
