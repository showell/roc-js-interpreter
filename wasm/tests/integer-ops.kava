// Integers through the operators wasm lowers as i64 where js-x86's facts
// have them (wasm/roc/LowerOperators.roc, `binary_lowered`): counters, `+ - *`, `%`,
// `Math.floor(a / b)`, the comparisons and `===`, an array's `.length`, a
// function's whole-number parameter, and the edges around them (2^31, 2^53,
// -0 from a product, `%` of negative dividends), held to node.
function digit(bits, place) {
  return Math.floor(bits / place) % 4;
}
function count_below(limit) {
  let n = 0;
  for (let i = 0; i < limit; i++) {
    if (i % 3 === 0) n++;
  }
  return n;
}
const places = [1024, 256, 64, 16, 4, 1];
let sum = 0;
for (let bits = 0; bits < 4096; bits++) {
  for (const place of places) sum = sum + digit(bits, place);
}
console.log(sum, places.length, places.length * 2 - 1);
console.log(count_below(100), count_below(0), count_below(3));
let a = 0;
let b = 0;
for (let i = 0; i < 50; i++) {
  a = a + i * i;
  b = b - i;
  if (a % 7 === 3 || b < -1200) a = a - 1;
}
console.log(a, b, a > b, a <= b, a === b, a !== b);
let wide = 2147483600;
for (let i = 0; i < 100; i++) wide++;
console.log(wide, wide - 2147483648, wide * 3);
let near = 9007199254740990;
let steps = 0;
for (let i = 0; i < 4; i++) {
  near = near + 1;
  steps += 2;
}
console.log(near, steps);
let z = 0;
for (let i = 0; i < 3; i++) z = z * -1;
console.log(z, 0 * -1, z * -1);
let r = 0;
for (let i = -9; i < 10; i += 3) r = r + (i % 4);
console.log(r, -9 % 4, -8 % 4, 9 % -4);
let q = 0;
for (let i = -20; i < 21; i += 5) q = q + Math.floor(i / 3);
console.log(q, Math.floor(-7 / 2), Math.floor(7 / -2), Math.floor(-0 / 5));
