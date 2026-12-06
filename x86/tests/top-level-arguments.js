// Arguments at the top level: a literal before a `const` read, and the
// read itself, pass as the Integers they are, as they do inside a function.
// A top-level `const` set from a literal before any code runs holds its
// number for good (KnownFunctions.held_numbers), so its read is that
// number; one set twice, set after code runs, or set from a fraction is
// read from its box as before. Each line's numbers are node's.

const low = 7;
const half = 0.5;
const huge = 9007199254740993;
let moved = 4;

function pair(a, b) {
  return a * 1000 + b;
}

function scaled(a, b) {
  return a * b;
}

console.log(pair(3, low), pair(-3, low), pair(low, 3), pair(low, -low));
console.log(scaled(3, half), scaled(-3, huge), scaled(low, huge));
moved = moved * 3;
console.log(pair(3, moved), pair(-0, low), scaled(-0, low));

const late = pair(2, low);
const after = 11;
console.log(late, pair(after, low), after % low, low * after);

function inside() {
  const lo = 7;
  return pair(3, lo) + pair(-3, lo);
}
console.log(inside());

for (let i = 0; i < 3; i++) console.log(pair(i, low), pair(low, i));
