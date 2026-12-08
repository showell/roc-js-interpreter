// The near miss of words.kava: an `i64[]` put in an array of arrays,
// which LaidOut.roc doesn't let words go (an item of an array is no use
// ItemLayouts' `uses_of` names), so every `i64[]` of the program stays an
// array of numbers, read, stored, pushed and walked as before.
function total(xs) {
  let sum = 0;
  for (const x of xs) sum = sum + x;
  return sum;
}
const xs = [5, -6, 7];
xs.push(8);
xs[0] = xs[1] * 2;
const rows = [xs, [1, 2]];
let sums = 0;
for (const row of rows) sums = sums * 100 + total(row);
console.log(sums, xs.length, rows.length);
