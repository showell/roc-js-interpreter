// Integer arithmetic that wasm does in i64 with its checks in i64
// (wasm/roc/LowerOperators.roc): i64 products whose range kava traps, by `i64.mul`
// when both operands are at most 2^26 in size and by doubles past it
// (`checked_product_instructions`), at 2^26, 2^31 and 2^53's edges, and
// one with a local pushed over it before its `+`; `divTrunc` and
// `divFloor` of two integers by `i64.div_s`
// (`integer_division_instructions`), by 1 and -1, and near 2^53; `%` of two
// integers by `i64.rem_s` (`integer_remainder_instructions`); loops whose
// counter's step has no range trap, up to 2^53 - 1 (`bounded_steps`); and
// each operation whose JavaScript answer is -0, which kava's integers hold
// as 0 (kava/LANGUAGE.md, "No -0"): `*`, `%`, the divisions, unary `-`,
// `*=`, `%=`, `toI32` and `toI64`.
// node prints -0 for those; the port is held to its checked build
// (kava/tests/wasm/integer-checked.checked.out), which prints 0.
function wide(s, d, k) {
  return s + d * k;
}
function lin(r, w, c) {
  return r * w + c;
}
function trunc(a, b) {
  return Math.trunc((a) / ( b));
}
function floor(a, b) {
  return Math.floor((a) / ( b));
}
function rem(a, b) {
  return a % b;
}
const edges = [0, 1, -1, 2, -2, 67108863, -67108863, 67108864, -67108864, 67108865, -67108865, 94906265, -94906265];
let sum = 0;
for (const d of edges) {
  for (const k of edges) sum = (sum * 31 + wide(0, d, k) % 1000000007) % 1000000007;
}
console.log(sum);
console.log(wide(0, 67108864, 67108864), wide(0, -67108864, 67108864), wide(1, 67108863, 67108863));
console.log(wide(0, 2147483648, 4194303), wide(-1, -2147483648, 4194303), wide(0, 4194303, -2147483648));
console.log(wide(0, 9007199254740991, 1), wide(0, -9007199254740991, 1), wide(0, 9007199254740991, -1), wide(0, 1, -9007199254740991));
console.log(wide(0, 94906265, 94906265), wide(-9007199254740991, 94906265, 94906265), wide(5, 0, -9007199254740991), wide(-5, -9007199254740991, 0));
const pairs = [7, 2, -7, 2, 7, -2, -7, -2, 0, -5, 0, 5, -1, 5, 1, -5, 6, -3, -6, 3, 9007199254740991, 2, -9007199254740991, 3, 9007199254740991, -1, -9007199254740991, -1, 9007199254740991, 9007199254740990, 9007199254740990, 9007199254740991, -9007199254740990, 9007199254740991, 2147483647, -1, -2147483648, -1];
for (let i = 0; i + 1 < pairs.length; i += 2) {
  const a = pairs[i];
  const b = pairs[i + 1];
  console.log(a, b, trunc(a, b), floor(a, b), rem(a, b));
}
console.log(lin(-5, 0, 0), lin(0, -5, 0), lin(199, 200, 199), lin(-94906265, 94906265, 5), lin(2147483648, 4194303, -1));
let near = 0;
for (let i = 9007199254740985; i < 9007199254740991; i++) near = near + (i - 9007199254740985);
const top = 9007199254740991;
for (let i = top - 3; i < top; i++) near = near + 1;
console.log(near);
let walked = 0;
for (let i = -50; i < 50; i++) walked = walked + Math.trunc((i) / ( 7)) * 3 + Math.floor((i) / ( 7)) + i % 7;
console.log(walked);
function negated(a) {
  return -a;
}
function negated32(a) {
  return -a;
}
const n = -0;
let x = 0;
x = -x;
let m = -5;
m *= 0;
let r = -6;
r %= 3;
console.log(negated(0), negated32(0), x, m, r, n, n, -0);
console.log(Math.min(0, rem(-6, 3)), Math.max(rem(-4, 2), 0), Math.trunc((walked - walked) / ( -3)));
