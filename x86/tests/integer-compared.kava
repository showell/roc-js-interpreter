// An ordering, `===` or `!==` of two Integers whose answer is a value, not
// a jump's test (OperatorLowering's `integer_compared_items`): each of the
// six operators kept, pushed and printed, with counters of both signs on
// either side, a literal on either side, equal sides, and answers met by
// another way (`||`, `?:`) or tested by an `if` that another way reaches.
// Each must give what node gives.
function main() {
  const kept = [];
  for (let i = -3; i < 4; i++) {
    for (let j = -2; j < 3; j++) {
      const less = i < j;
      const atMost = i <= j;
      kept.push(less);
      kept.push(atMost);
      kept.push(i > j);
      kept.push(i >= j);
      kept.push(i === j);
      kept.push(i !== j);
    }
  }
  let trues = 0;
  for (const answer of kept) if (answer) trues++;
  const literals = [];
  for (let k = -2; k < 3; k++) {
    for (const v of [k < 0, 0 < k, k <= 1, 2 >= k, k === 1, -1 !== k]) literals.push(v);
  }
  const met = [];
  for (let m = 0; m < 5; m++) {
    const either = m < 1 || m > 3;
    const chosen = m >= 2 ? m === 2 : m !== 0;
    let joined = 0;
    if (m === 4 || m < 2) joined = 1;
    met.push(either);
    met.push(chosen);
    met.push(joined);
  }
  console.log(kept.length, trues, literals.join(","), met.join(","));
}

main();
