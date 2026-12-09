// A truncating division and a `%` of the same two integers, which
// js-to-wasm makes with one division (wasm/roc/LowerDivisions.roc): the
// division first and the `%` first, a floored division, every sign, a
// dividend near 2^53, an i32 pair, a pair in a loop, and two that aren't
// paired: a write between and the operands crossed.
function forward(a, b) {
  const q = Math.trunc((a) / (b));
  const r = a % b;
  return q * 1000 + r;
}
function reverse(a, b) {
  const r = a % b;
  const q = Math.trunc((a) / (b));
  return q * 1000 + r;
}
function floored(a, b) {
  const q = Math.floor((a) / (b));
  const r = a % b;
  return q * 1000 + r;
}
function flooredAfter(a, b) {
  const r = a % b;
  const q = Math.floor((a) / (b));
  return q * 1000 + r;
}
function narrow(a, b) {
  const q = Math.trunc((a) / (b));
  const r = a % b;
  return q * 1000 + r;
}
function written(a, b) {
  const q = Math.trunc((a) / (b));
  a = a + 1;
  const r = a % b;
  return q * 1000 + r;
}
function crossed(a, b) {
  const q = Math.trunc((a) / (b));
  const r = b % a;
  return q * 1000 + r;
}
function walk(n, w) {
  let sum = 0;
  for (let i = -n; i < n; i++) {
    const row = Math.trunc((i) / (w));
    const column = i % w;
    sum = sum + row * 1000 + column;
  }
  return sum;
}
console.log(forward(17, 5), forward(-17, 5), forward(17, -5), forward(-17, -5), forward(3, 5), forward(-3, 5), forward(0, 7), forward(-15, 5));
console.log(forward(9007199254740991, 9007199254740), forward(-9007199254740991, 9007199254740), forward(-9007199254740991, -9007199254740));
console.log(reverse(17, 5), reverse(-17, 5), reverse(17, -5), reverse(-17, -5), reverse(-3, 5), reverse(0, 7), reverse(-9007199254740991, 9007199254740));
console.log(floored(17, 5), floored(-17, 5), floored(17, -5), floored(-17, -5), floored(-3, 5), floored(-15, 5));
console.log(flooredAfter(17, 5), flooredAfter(-17, 5), flooredAfter(17, -5), flooredAfter(-17, -5), flooredAfter(-3, 5));
console.log(narrow(2147483647, 2147483), narrow(-2147483648, 2147483), narrow(-17, 5), narrow(17, -5));
console.log(written(17, 5), written(-17, 5), written(14, 5), crossed(17, 5), crossed(-17, 5), crossed(5, 17));
console.log(walk(30, 7), walk(30, -4), walk(0, 3));
