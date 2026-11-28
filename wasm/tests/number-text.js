// The hard cases of a number's text (wasm/roc/NumberText.roc): the least
// and the greatest doubles, sums that are not what they look, the doubles
// either side of each place the layout changes form (1e21, 1e-6, 1e-7), 2^53
// and its neighbours, -0, NaN and the infinities, printed by console.log
// and spelled by a string's `+`, which writes -0 as "0".
const tiny = 5e-324;
console.log(tiny, 2 * tiny, 3 * tiny, 1e-323, 2.2250738585072014e-308, 2.225073858507201e-308);
console.log(1.7976931348623157e308, 1.7976931348623155e308, 8.98846567431158e307);
console.log(0.1 + 0.2, 0.3, 0.1 * 3, 1 / 3, 2 / 3, 100 / 3);
const big = 1e21;
console.log(big, big - 65536, big + 131072, 999999999999999900000, 1e22, 1e23);
console.log(0.000001, 0.000001 - 1e-22, 0.000001 + 1e-22, 0.0000001, 1e-7 - 1e-23, 1e-7 + 1e-23);
const two53 = 9007199254740992;
console.log(two53, two53 - 1, two53 + 1, two53 + 2, -two53, -two53 + 1, -two53 - 2);
console.log(123456789012345680000, 12345678901234567, 1234567890123456.7, 5e-7, 1.5e300);
console.log(-0, 0, NaN, Infinity, -Infinity, -1e-300, -123.456);
console.log("" + -0, "" + 0.1, "n=" + (0.1 + 0.2), "" + 5e-324 + ";" + 1e21 + ";" + -Infinity);
