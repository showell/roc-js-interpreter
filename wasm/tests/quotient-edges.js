// Quotients of i64s at the edges of the range: js-to-wasm tests a quotient's
// range only where it can leave the trap's (x86/roc/QuotientRange.roc), which
// for an i64 is never, since a quotient's size is at most its dividend's.
// These reach the edges, truncated and floored, and pass with no trap; the
// i32 quotient that does leave its range traps (traps/div-trunc-i32.kava,
// traps/div-floor-i32.kava).
function truncated(a, b) {
  return Math.trunc(a / b);
}
function floored(a, b) {
  return Math.floor(a / b);
}
console.log(truncated(9007199254740991, -1), truncated(-9007199254740991, -1), truncated(-9007199254740991, 1));
console.log(floored(-9007199254740991, 2), floored(9007199254740991, -2), floored(-9007199254740991, -1));
console.log(floored(-1, 2), floored(1, -2), floored(9007199254740991, 9007199254740991), truncated(-9007199254740991, 9007199254740991));
