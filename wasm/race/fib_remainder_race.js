// The wasm race candidate: F(n) mod m in doubles, the loop of
// wasm/tests/fib-remainder.js, at a size node runs in about a second of CPU
// (60 million steps: 30 million took 0.53 s of CPU on the box, 2026-11-28),
// for the ladder's wasm column (wasm/SPLIT.md, "The benchmarks"). m is 2^52 - 1, the largest modulus
// whose sums (each below 2m) stay exact integers in a double, where an
// inexact remainder would show; js-to-wasm's `%` takes it as i64's exact
// `rem_s` (wasm/roc/LowerOperators.roc). wasm/bench.shale runs it beside the tests.
function fib_remainder(n, m) {
  let a = 0;
  let b = 1;
  for (let i = 0; i < n; i++) {
    const sum = (a + b) % m;
    a = b;
    b = sum;
  }
  return a;
}
console.log(fib_remainder(60000000, 4503599627370495));
