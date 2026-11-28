// The computation wasm/roc/FibonacciRemainder.roc's module makes, in plain JavaScript:
// F(n) mod m, stepping a, b = b, (a + b) % m from a = 0 and b = 1, in
// doubles. wasm/fibonacci_remainder.shale holds the module's output to this one's.
//
//   node wasm/fibonacci_remainder.js <n> <m>
const n = Number(process.argv[2]);
const m = Number(process.argv[3]);
let a = 0;
let b = 1;
for (let i = 0; i < n; i++) {
  const sum = (a + b) % m;
  a = b;
  b = sum;
}
console.log(a);
