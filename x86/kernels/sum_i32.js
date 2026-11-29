// sum_i32.js: a sum of whole numbers in a loop, N times, each step's
// value its counter's low byte. sum_i32.kava is the same loop typed i32,
// whose `s += i & 255` traps past 2^31 - 1 as Roc's I32 does, and
// sum_i32.roc is its twin.
const N = 5000000;

function total(n) {
  let s = 0;
  for (let i = 0; i < n; i++) s += i & 255;
  return s;
}

console.log(total(N));
