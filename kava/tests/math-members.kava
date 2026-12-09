// `Math` read as `Math.<name>`, a name on kava's list (KavaCost.math_members),
// the near miss of refused/math-*.kava; and a program's own `Math`, a
// local, is its own, whatever it holds.
const x = 2;
console.log(Math.sqrt(x), Math.floor(Math.PI), Math.max(1, x));
function ownMath() {
  const Math = { pow: (a, b) => a * b };
  return Math.pow(3, 4);
}
console.log(ownMath());
