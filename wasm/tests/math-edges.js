// The methods of Math that are wasm instructions, at their edges, held to
// node (wasm/roc/Math.roc): rounding of ±0.5, -0, the infinities, NaN,
// numbers about 2^52 and 2^53 and huge ones; min and max with NaN and
// with -0 and +0 either way round; fround's rounding, ties to even.
const big = 4503599627370496;
const huge = 1e308;
const tiny = 5e-324;
let zero = 0;
let negative_zero = -zero;
function rounded(x) {
  console.log(Math.floor(x), Math.ceil(x), Math.trunc(x));
}
rounded(0.5);
rounded(-0.5);
rounded(1.5);
rounded(-1.5);
rounded(negative_zero);
rounded(zero);
rounded(Infinity);
rounded(-Infinity);
rounded(NaN);
rounded(big - 0.5);
rounded(-big + 0.5);
rounded(big + 1);
rounded(big * 2 - 1);
rounded(big * 2 + 2);
rounded(huge);
rounded(-huge);
rounded(tiny);
rounded(-tiny);
rounded(0.9999999999999999);
rounded(-0.9999999999999999);
console.log(Math.min(zero, negative_zero), Math.min(negative_zero, zero));
console.log(Math.max(zero, negative_zero), Math.max(negative_zero, zero));
console.log(Math.min(NaN, 1), Math.min(1, NaN), Math.max(NaN, 1), Math.max(1, NaN));
console.log(Math.min(3, NaN, 1), Math.max(-Infinity, 2, 7), Math.min(), Math.max());
console.log(Math.min(4), Math.max(negative_zero), Math.min(-Infinity, huge));
console.log(Math.abs(negative_zero), Math.abs(-Infinity), Math.abs(NaN), Math.abs(-tiny));
console.log(Math.sqrt(negative_zero), Math.sqrt(-1), Math.sqrt(2), Math.sqrt(Infinity));
console.log(Math.fround(0.1), Math.fround(1.5), Math.fround(16777217), Math.fround(16777219));
console.log(Math.fround(3.4028235677973366e38), Math.fround(1e39), Math.fround(-1e39));
console.log(Math.fround(negative_zero), Math.fround(tiny), Math.fround(NaN), Math.fround(1.401298464324817e-45));
console.log(Math.fround(2.1019476964872256e-45), Math.fround(-huge));
