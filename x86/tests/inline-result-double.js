// inlined: 3 sites, 42 instructions
// Written for the result slot of parked/x86-intrun (x86/fourteen/STEP_STUDY.md,
// "Recommendation 3"), and kept as a test of inlining: its near misses, a leaf with
// one return a double among Integers (`scaled`'s half), and one whose
// returns are an Integer and a string. Their results meet as a number and
// as a value, and must give what node gives, the half included (the
// total less it, since console.log prints whole numbers alone yet).
function scaled(n) {
  if (n === 3) return 0.5;
  if (n > 5) return n - 5;
  return n;
}

function label(n) {
  if (n % 3 === 0) return "fizz";
  return n;
}

function main() {
  let total = 0;
  let twice = 0;
  const words = [];
  for (let i = 0; i < 12; i = i + 1) {
    total = total + scaled(i);
    twice = twice + scaled(i) * 2;
    words.push(label(i));
  }
  console.log(total - 0.5, twice, words);
}

main();
