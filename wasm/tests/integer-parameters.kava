// Parameters js-x86's facts settle at an Integer, which wasm passes as raw
// i64s (wasm/roc/LowerSignatures.roc, `integer_signatures`): a counter passed down, a
// literal argument (an i64 constant at the call), a negative argument (a
// difference: a literal `-5` is a negation, a double, and makes its
// parameter a number), a parameter rounded down by `Math.floor(n / w)`, two
// parameters of which one is an integer and one a fraction, a parameter
// written with a fraction inside its function (an f64 still), and a
// recursion, held to node.
function scaled(i, k) {
  return i * k + 1;
}
function halves(n, x) {
  return n + x;
}
function rewritten(n) {
  n = n / 4;
  return n;
}
function down(n) {
  if (n <= 0) return 0;
  return n + down(n - 1);
}
function bucket(n, w) {
  return Math.floor(n / w);
}
function digit(bits, place) {
  return Math.floor(bits / place) % 4;
}
let total = 0;
for (let i = 0; i < 13; i++) total = total + scaled(i - 6, 3);
console.log(total, scaled(-5, 2), scaled(0, 0));
let buckets = 0;
for (let i = 0; i < 21; i++) buckets = buckets + bucket(i - 10, 4) * 100 + bucket(i, 3);
console.log(buckets);
let mixed = 0;
for (let i = 0; i < 5; i++) mixed = mixed + halves(i, 0.25);
console.log(mixed);
let last = 0;
for (let i = 0; i < 10; i++) last = i;
console.log(scaled(last, 7), rewritten(last), rewritten(3));
console.log(down(10), down(0), down(-3));
let digits = 0;
for (let bits = 0; bits < 1000; bits++) digits = digits + digit(bits, 16) + digit(bits, 1);
console.log(digits);
