// arguments: 12
// The near miss of argv-constants.kava: a call of the program's own function
// above BASE ends the opening run (KnownFunctions.roc's `opening_numbers`),
// since a function the program made could read BASE before its set, so
// BASE stays a cell; every value must be node's.
function first() {
  return Number(process.argv[2]) | 0;
}
const rounds = first();
const BASE = 7;
function plusBase(x) {
  return x + BASE;
}
console.log(rounds, plusBase(rounds));
