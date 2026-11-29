// ToInt32 by `| 0` and a floored division of integers, at their edges:
// fractions either way round, -0, NaN, the infinities, 2^31, 2^32 and past
// them, and quotients of every sign pair, whole and not.
const xs = [0, -0, 0.5, -0.5, 1.9, -1.9, 2147483647, 2147483648, -2147483648, -2147483649, 4294967296, 4294967297, 1e10, -1e10, 9007199254740991, NaN, Infinity, -Infinity];
let line = "";
for (const x of xs) line = line + " " + (x | 0);
console.log(line);
const pairs = [[7, 2], [-7, 2], [7, -2], [-7, -2], [6, 3], [-6, 3], [0, 5], [-1, 3], [2147483647, 2], [-2147483648, 7]];
let quotients = "";
for (const p of pairs) quotients = quotients + " " + Math.floor(p[0] / p[1]);
console.log(quotients);
let h = 0;
for (let i = 0; i < 1000; i++) h = (h * 31 + i) | 0;
console.log(h);
