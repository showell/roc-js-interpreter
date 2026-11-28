// The narrowing where an equality of two Integers fails, written for
// parked/x86-intrun (x86/fourteen/STEP_STUDY.md, "Recommendation 3"),
// whose `narrowed_apart` made it: a range with the
// value tested at one end drops it, so `i - 1` stays at least 0 and `%`
// takes it as an Integer. Each case must give what node gives: an end
// dropped (`i === 0`, `i === 5`), a value inside the range that drops
// nothing, so `i - 2` may be negative and `%` gives -1 and -0, and the
// same through `!==`.
function main() {
  const seen = [];
  let low = 0;
  let high = 0;
  let inside = 0;
  let apart = 0;
  for (let i = 0; i < 6; i++) {
    if (i === 0) low = low + 100;
    else {
      low = low + (i - 1) % 2;
      seen.push(i - 1);
    }
    if (i === 5) high = high + 100;
    else high = high + (5 - i) % 3;
    if (i === 3) inside = inside + 100;
    else inside = inside + ((i - 2) % 2) * 10 + i;
    if (i !== 0) apart = apart + (i - 1) % 4;
    else apart = apart + 1000;
  }
  const negative = [];
  for (let j = -2; j < 3; j++) {
    if (j === -2) continue;
    negative.push((j + 1) % 2);
  }
  console.log(low, high, inside, apart, seen, negative);
}

main();
