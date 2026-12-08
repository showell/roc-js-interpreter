// Conditionals of two integer arms after a comparison, which js-to-wasm
// makes an `i64` `select` with no branch (wasm/roc/LowerSelects.roc): arms 1
// and 0 either way round, two other literals, a negated one, two integer
// variables, each on both sides of its boundary, returned, stored, added
// into a variable and divided as a number. Fib's carry is one, in a loop,
// and its product `c * BASE` is made with no range test, the carry's
// variable holding only 0 or 1. Beside them, the near misses that keep the
// branch: an arm that calls, a fraction, a `number` variable, a literal past
// 2^53, a top-level const, a literal -0; and a product whose operand isn't
// proved small.
const BASE = 10000000;

function carry(s) {
  return s >= BASE ? 1 : 0;
}
function notCarry(s) {
  return s >= BASE ? 0 : 1;
}
function pick(a, b) {
  return a < b ? 7 : -3;
}
function above(a, b, x, y) {
  let r = 0;
  r = a > b ? x : y;
  return r;
}
function same(a, b, x, y) {
  const r = a === b ? x : y;
  return r;
}
function apart(a, b, x) {
  let r = 1;
  r += a !== b ? x : 0;
  return r - 1;
}
function small(a, b) {
  const r = a < b ? 2147483647 : -2147483648;
  return r;
}
function halved(a, b) {
  return (a < b ? 3 : 4) / 2;
}
function twice(x) {
  return x * 2;
}
function called(a, b) {
  return a < b ? twice(a) : 0;
}
function fraction(a, b) {
  return a < b ? 0.5 : 1;
}
function doubled(a, b, d) {
  return a < b ? d : 0;
}
function past(a, b) {
  return a < b ? 9007199254740994 : 0;
}
function upTo(a, b) {
  return a <= b ? BASE : -1;
}
function negativeZero(a, b) {
  return a < b ? -0 : 1;
}
// A step of fib: a += b in base 10^7 limbs.
function addInto(a, b) {
  let c = 0;
  let i = 0;
  while (i < a.length) {
    const s = a[i] + b[i] + c;
    c = s >= BASE ? 1 : 0;
    a[i] = s - c * BASE;
    i = i + 1;
  }
  if (c > 0) a.push(c);
}
function limbs(a) {
  let out = "";
  for (let i = 0; i < a.length; i++) out = out + " " + a[i];
  return out;
}
function sums() {
  const x = [9999999, 9999999, 5];
  addInto(x, [1, 0, 4]);
  const z = [9999999, 9999999];
  addInto(z, [9999999, 9999999]);
  console.log(limbs(x), limbs(z));
}
// The carry's variable is written with a parameter too, so its product
// keeps its test.
function scaled(k, n) {
  let c = 0;
  let total = 0;
  for (let i = 0; i < n; i++) {
    c = i >= 2 ? 1 : 0;
    total = total + c * BASE;
  }
  c = k;
  return total + c * BASE;
}

console.log(carry(9999999), carry(10000000), carry(10000001), carry(-5));
console.log(notCarry(9999999), notCarry(10000000), notCarry(10000001));
console.log(pick(1, 2), pick(2, 2), pick(3, 2), pick(-9007199254740991, 9007199254740991));
console.log(above(3, 2, 11, 12), above(2, 2, 11, 12), above(1, 2, 11, 12));
console.log(above(5, 4, -9007199254740991, 9007199254740991), above(4, 5, -9007199254740991, 9007199254740991));
console.log(same(4, 4, 5, 6), same(4, 3, 5, 6), same(-1, -1, 0, 1));
console.log(apart(4, 4, 8), apart(4, 5, 8), apart(5, 4, -8));
console.log(small(1, 2), small(2, 2), small(-2147483648, 2147483647));
console.log(halved(1, 2), halved(2, 1));
console.log(called(1, 2), called(2, 1), fraction(1, 2), fraction(2, 1), doubled(1, 2, 0.5), doubled(2, 1, 0.5));
console.log(past(1, 2), past(2, 1), upTo(1, 2), upTo(3, 2));
console.log(negativeZero(1, 2), negativeZero(2, 1), 1 / negativeZero(1, 2));
sums();
console.log(scaled(3, 4), scaled(900719925, 0));
