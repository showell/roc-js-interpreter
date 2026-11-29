// Numbers that are not integers of at most 2^53, written as node writes
// them: the shortest digits that read back as the number, the closest of
// them, with an exponent below 1e-6 and from 1e21 up (x86/roc/NumberShortest.roc).
console.log(0.5, 0.1 + 0.2, 123.456, 1 / 3, 2 / 3, -1 / 3, 5e-7, 1e-7, 0.000001);
console.log(1e21, 1e22, 123456789012345680000, 9007199254740992 + 0.5, 9007199254740992 * 2 + 2, 18446744073709551616);
console.log(-0, 0 * -1, NaN, Infinity, -Infinity, 0.1 * 3, 1.5e-10, -2.5, 1234.5678);
console.log(5e-324, 2.2250738585072014e-308, 2.225073858507201e-308, 1.7976931348623157e308);
console.log(4.35, 0.3, 100.25, 1e300 * 10, 1 / 7, 9.5367431640625e-7, 1e-6 / 3);
console.log(Math.PI, Math.E, Math.sqrt(2), 0.1 + 0.7, 1.005 * 1000, 3 * 1.1);
const halves = [];
for (let i = -3; i < 4; i++) {
  halves.push(i / 4);
}
console.log(halves);
console.log([0.5, 1e21], { x: 1.25, y: -1e-9 });
console.log("" + 0.25 + " " + 1e25 + " " + -0 + " " + String(1 / 3));
console.log(`${1 / 1048576} and ${1180591620717411303424} and ${12345678.9}`);
let sum = 0;
for (let i = 0; i < 10; i++) {
  sum = sum + 0.1;
}
console.log(sum, sum * 1e20, sum * 1e21, sum / 1e6, sum / 1e7);
