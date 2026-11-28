// Values of no kind through every bitwise operator, each operand made its
// 32-bit integer in line (`cvttsd2si`, the call kept for what gives -2^63):
// -0, NaN, the infinities, fractions, the edges of 32 bits signed and
// unsigned, numbers past 2^32, 2^53 and 2^63, and the least doubles.
// Functions held in values take them, an array of mixed items holds them,
// and each compound assignment and `~` takes them too.
const values = [0, -0, 0.5, -0.5, 1.9, -1.9, 255.5, -255.5, NaN, Infinity, -Infinity,
  2147483647, 2147483647.5, 2147483648, -2147483648, -2147483648.5, -2147483649,
  4294967295, 4294967296, 4294967297, -4294967295, -4294967296, -4294967297,
  6442450943.75, 9007199254740991, -9007199254740991, 9007199254740994,
  9223372036854774784, 9223372036854775808, -9223372036854775808,
  18446744073709551616, 19342813113834067e6, -19342813113834067e6,
  19342813113834067e9, -19342813113834067e9, 1180591620717411303424,
  1e300, -1e300, 5e-324, -5e-324];
const counts = [0, 1, 7, 31, 32, 33, -1, 0.5, NaN, 4294967297];
const names = ["&", "|", "^", "<<", ">>", ">>>", "~"];
const ops = [
  (a, b) => a & b,
  (a, b) => a | b,
  (a, b) => a ^ b,
  (a, b) => a << b,
  (a, b) => a >> b,
  (a, b) => a >>> b,
  (a, b) => ~a,
];
for (let k = 0; k < ops.length; k++) {
  const op = ops[k];
  for (let i = 0; i < values.length; i++) {
    const a = values[i];
    const row = [];
    for (const b of counts) row.push(op(a, b));
    console.log(names[k], i, row.join(" "));
  }
}

// The same edges as the right side, against a few left sides.
for (let k = 0; k < ops.length; k++) {
  const op = ops[k];
  const row = [];
  for (const a of [-1, 1, 0x55555555, -0x80000000]) {
    for (const b of values) row.push(op(a, b));
  }
  console.log(names[k], row.join(" "));
}

// An array whose items have no kind, read in a loop.
const mixed = [3, "pad", 7.5, -2147483649, 4294967297, NaN, -0, 1e19];
let folded = 0;
for (let i = 0; i < mixed.length; i++) {
  if (i === 1) continue;
  const v = mixed[i];
  folded = (folded * 33) ^ (v >> 1) ^ (v & 255) ^ (v >>> 3) ^ (v << 5) ^ (v | 1) ^ ~v;
  console.log(i, v >> 1, v & 1, v >>> 0, ~v);
}
console.log(folded);

// Compound assignments on a value of no kind.
function pick(n) {
  if (n > 100) return "big";
  return values[n];
}
for (let n = 0; n < values.length; n++) {
  let x = pick(n);
  let y = pick(n);
  let z = pick(n);
  x &= 0xFFFF;
  y ^= -1;
  z >>= 4;
  let u = pick(n);
  u >>>= 1;
  let s = pick(n);
  s <<= 2;
  let o = pick(n);
  o |= 0;
  console.log(n, x, y, z, u, s, o);
}
