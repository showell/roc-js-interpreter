// arguments: 12
// The argv line above the top-level constants (KnownFunctions.roc's
// `opening_numbers`): lines that read only builtins on primitives keep the
// opening run going, so BASE is still a number held for good (the expects
// beside `opening_numbers` hold that); every value must be node's.
const ROUNDS = 3;
const rounds = process.argv.length > 2 ? Number(process.argv[2]) | 0 : ROUNDS;
const half = Math.floor(rounds / 2) + Math.max(Number("4"), -1);
const BASE = 7;
function plusBase(x) {
  return x + BASE;
}
console.log(rounds, half, plusBase(rounds), plusBase(half));
