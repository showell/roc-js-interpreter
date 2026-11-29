// `Math.floor(a / b)` of Integers, which wasm lowers to `i64.div_s` where
// js-x86's facts fuse the `/` and the call (a divisor at least 1), rounded
// down for a dividend below 0; and the pairs the facts leave to doubles, a
// divisor that may be 0 or negative, whose floor is Infinity, NaN or -0 as
// JavaScript's; and `%` of Integers, whose -0 the facts keep a double's,
// held to node. A literal `-9` is a negation, a double, so a negative
// Integer here is a difference (`i - 20`).
function floor_sum(from, to, by) {
  let s = 0;
  for (let i = from; i < to; i++) s = s + Math.floor((i - 50) / by);
  return s;
}
let down = 0;
for (let i = 0; i < 41; i++) down = down + Math.floor((i - 20) / 3);
console.log(down, floor_sum(0, 50, 4), floor_sum(40, 60, 7), floor_sum(50, 100, 1));
let exact = 0;
for (let i = 0; i < 25; i += 4) exact = exact + Math.floor((i - 12) / 4);
console.log(exact);
let odd = 0;
for (let i = 0; i < 9; i++) odd = odd + Math.floor((i - 4) / 2) * 10 + Math.floor((i - 4) / 9);
console.log(odd);
let big = 0;
for (let i = 0; i < 3; i++) big = big + Math.floor((9007199254740000 - i) / 1000);
console.log(big);
let wide = 0;
for (let i = 0; i < 3; i++) wide = wide + Math.floor((i - 9007199254740000) / 1000);
console.log(wide);
let by = 0;
for (let i = 0; i < 7; i++) by = by + Math.floor(17 / (i + 1));
console.log(by);
for (let d = 0; d < 5; d++) {
  console.log(d - 2, Math.floor(5 / (d - 2)), Math.floor((0 - 5) / (d - 2)), Math.floor(0 / (d - 2)));
}
for (let i = 0; i < 13; i += 3) {
  const n = i - 6;
  console.log(n, n % 3, n % 4, n % (0 - 4), Math.floor(n / 2), Math.floor(n / 1));
}
let rem = 0;
for (let i = 0; i < 30; i++) rem = rem + (i % 7);
console.log(rem, Math.floor(-7 / 2), Math.floor(7 / -2), Math.floor(-0 / 5));
