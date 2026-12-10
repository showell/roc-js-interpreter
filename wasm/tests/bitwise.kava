// The bitwise operators of numbers, each operand made ToInt32's: whole
// numbers either side of 0, fractions (truncated toward 0), numbers past
// 2^31, 2^32, 2^53 and 2^63 (taken modulo 2^32), -0, NaN and the
// infinities (0), shift counts past 31 and negative (modulo 32), and `>>>`
// read unsigned.
function show(a, b) {
  console.log(a & b, a | b, a ^ b, a << b, a >> b, a >>> b, ~a, ~b);
}

show(12, 10);
show(-1, 1);
show(-12, 3);
show(3.7, -3.7);
show(2147483647, 1);
show(2147483648, 31);
show(4294967296 + 5, 33);
show(-4294967301, -1);
show(9007199254740993, 2);
show(1e300, 7);
show(-0, 0);
show(0 / 0, 1 / 0);
show(-1 / 0, 32);
show(9223372036854775808, 4);
show(-9223372036854777856, 6);

// In loops: a hash folded with `^` and `>>>`, and bits counted.
function hash(n) {
  let h = 2166136261;
  let i = 0;
  while (i < n) {
    h = h ^ (i & 255);
    h = (h * 16777619) >>> 0;
    i = i + 1;
  }
  return h;
}
console.log(hash(10), hash(1000));

function bits(x) {
  let count = 0;
  while (x !== 0) {
    count = count + (x & 1);
    x = x >>> 1;
  }
  return count;
}
console.log(bits(0), bits(255), bits(-1), bits(2863311530));
let flags = 0;
flags |= 4;
flags |= 1;
flags &= ~4;
flags ^= 8;
flags <<= 2;
flags >>= 1;
console.log(flags, flags >>> 0, ~~-5.9, 1 << 31, (1 << 31) >>> 0);
