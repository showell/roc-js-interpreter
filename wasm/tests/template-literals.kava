// Template literals with numbers, booleans and strings interpolated,
// exactly as node writes them: integers, fractions, -0, NaN, the
// infinities, 1e21, a boolean of a comparison, the empty template, a
// template with no substitution, adjacent substitutions, one nested in
// another, one in a function and one grown in a loop.
const n = 42;
const s = "str";
console.log(`n is ${n}, s is ${s}, ok is ${n > 1}`);
console.log(`${0.1 + 0.2}|${-0}|${0 / 0}|${1 / 0}|${-1 / 0}|${1e21}|${123456789012}`);
console.log(`${true}${false}${n === 42}`);
console.log(``.length, `plain`, `${""}`.length, `${s}${s}${s}`);
console.log(`a${`b${n}c`}d`);
console.log(`é${"ü"}😀${n}`, `é${"ü"}😀${n}`.length);
function label(x, big) {
  return `[${x}:${big}]`;
}
let row = "";
for (let i = 0; i < 5; i++) row = `${row}${label(i * 1.5, i > 2)}`;
console.log(row);
console.log(`${label(-0, false)} ${`${`${n}`}`}`);
