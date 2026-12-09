// The edges an integer kind must get right, held to node (wasm/SPLIT.md's
// lane 6; x86/README.md, "An integer kind"): ±2^31, 2^53's edges, -0 from a
// product and a remainder, `%` of negative dividends, division by 0, and
// counters that leave i32's range or pass 2^53. Every number here is an
// f64 today; a lowering that keeps some of them as integers must still
// print node's lines.
let big = 2147483647;
console.log(big + 1, -big - 1, -big - 2, big * 2);
let edge = 9007199254740991;
console.log(edge + 1, edge + 2, -edge - 1, -edge - 2);
let zero = 0;
console.log(zero * -1, -1 * zero, zero * -5 + 0, 0 - zero);
console.log(-7 % 3, -6 % 3, 7 % -3, -0 % 5, 5 % -5);
console.log(1 / zero, -1 / zero, zero / zero, 7 / 2);
let i = 2147483640;
let steps = 0;
while (i < 2147483660) {
  i++;
  steps++;
}
console.log(i, steps);
let j = -2147483640;
while (j > -2147483660) {
  j -= 3;
}
console.log(j);
// Past 2^53 a double's + 1 rounds: k stops at 2^53.
let k = 9007199254740980;
let n = 0;
while (n < 15) {
  k = k + 1;
  n++;
}
console.log(k, n);
let p = 1;
for (let q = 0; q < 40; q++) {
  p = p * 3;
}
console.log(p);
let m = 0;
for (let r = 0; r < 10; r++) {
  m = (m * 31 + r) % 1000003;
}
console.log(m);
let down = 0;
for (let s = 0; s < 5; s++) {
  down = down - s;
}
console.log(down, down % 4, down * 0);
