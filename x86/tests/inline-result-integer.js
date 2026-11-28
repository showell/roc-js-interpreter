// inlined: 2 sites, 34 instructions
// Written for the result slot of parked/x86-intrun (x86/fourteen/STEP_STUDY.md,
// "Recommendation 3"), where an inlined leaf's returns meet in one slot, so
// a leaf whose every return is an Integer gives one: `bucket`'s result is
// an index and a dividend, `clamp`'s is stepped and compared, and both
// must give what node gives, at each end of their ranges.
function bucket(n) {
  if (n < 10) return 0;
  if (n < 100) return 1;
  if (n < 1000) return 2;
  return 3;
}

function clamp(x) {
  if (x > 40) return 40;
  if (x < 3) return 3;
  return x;
}

function main() {
  const counts = [0, 0, 0, 0];
  const names = ["one digit", "two digits", "three digits", "more"];
  let odd = 0;
  let total = 0;
  for (let i = 0; i < 2000; i = i + 7) {
    const b = bucket(i);
    counts[b] = counts[b] + 1;
    odd = odd + (b % 2);
    const c = clamp(i % 50);
    total = total + c * 2 - 1;
    if (c === 40) total = total + 1000;
  }
  console.log(counts, odd, total, names[bucket(5)], names[bucket(5000)]);
}

main();
