// integer-select.js: kava/tests/integer-select.kava as plain JavaScript,
// where the integers are js-x86's own (counters, parameters every call
// passes one): the conditionals of two integer arms after a compare of two
// integers that js-x86 makes with no jump (x86/roc/Lowering.roc,
// `integer_select`), and the near misses that keep the branch.
const BASE = 10000000;
const BIG = 9007199254740994;

function carry(s) {
  return s >= BASE ? 1 : 0;
}
function notCarry(s) {
  return s >= BASE ? 0 : 1;
}
function pick(a, b) {
  return a < b ? 7 : -3;
}
function upTo(a, b) {
  return a <= b ? BASE : -1;
}
function above(a, b, x, y) {
  return a > b ? x : y;
}
function same(a, b, x, y) {
  return a === b ? x : y;
}
function apart(a, b, x) {
  return a !== b ? x : 0;
}
function small(a, b) {
  return a < b ? 2147483647 : -2147483648;
}
function widened(a, b) {
  return (a < b ? 2147483647 : 0) + 1;
}
function twice(x) {
  return x * 2;
}
function called(a, b) {
  return a < b ? twice(a) : 0;
}
function doubled(a, b, d) {
  return a < b ? d : 0;
}
function past(a, b) {
  return a < b ? 9007199254740994 : 0;
}
function held(a, b) {
  return a < b ? BIG : 1;
}
function negativeZero(a, b) {
  return a < b ? -0 : 1;
}
let counted = 0;
function stepped(a, b) {
  return a < b ? counted++ : 0;
}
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

console.log(carry(9999999), carry(10000000), carry(10000001), carry(-5));
console.log(notCarry(9999999), notCarry(10000000), notCarry(10000001));
console.log(pick(1, 2), pick(2, 2), pick(3, 2), pick(-9007199254740991, 9007199254740991));
console.log(upTo(1, 2), upTo(2, 2), upTo(3, 2));
console.log(above(3, 2, 11, 12), above(2, 2, 11, 12), above(1, 2, 11, 12));
console.log(above(5, 4, -9007199254740991, 9007199254740991), above(4, 5, -9007199254740991, 9007199254740991));
console.log(same(4, 4, 5, 6), same(4, 3, 5, 6), same(-1, -1, 0, 1));
console.log(apart(4, 4, 8), apart(4, 5, 8), apart(5, 4, -8));
console.log(small(1, 2), small(2, 2), small(-2147483648, 2147483647));
console.log(widened(1, 2), widened(2, 1));
console.log(called(1, 2), called(2, 1), doubled(1, 2, 0.5), doubled(2, 1, 0.5));
console.log(past(1, 2), past(2, 1), held(1, 2), held(2, 1));
console.log(negativeZero(1, 2), negativeZero(2, 1), 1 / negativeZero(1, 2));
console.log(stepped(1, 2), stepped(2, 1), stepped(1, 2), counted);
const x = [9999999, 9999999, 5];
const y = [1, 0, 4];
addInto(x, y);
console.log(x.join(" "));
const z = [9999999, 9999999];
addInto(z, [9999999, 9999999]);
console.log(z.join(" "));
