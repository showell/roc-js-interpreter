// F(n) mod m in doubles, as wasm/fibonacci_remainder.js steps it, at the
// moduli its cases reach: a small one, a prime past 2^32 and 2^52 - 1.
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
console.log(fib_remainder(0, 1000));
console.log(fib_remainder(10, 1000));
console.log(fib_remainder(1000, 1000000007));
console.log(fib_remainder(100000, 4503599627370495));
