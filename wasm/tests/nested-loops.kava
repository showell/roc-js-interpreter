// Nested loops with `break` and `continue`, a `while` and a `do ... while`.
// The inner loop leaves by a plain `break` where it was `continue outer`,
// the same at the end of the outer loop's body (a labelled `continue` is
// refused in KavaScript); its `break outer` stays.
let total = 0;
outer: for (let i = 0; i < 10; i++) {
  for (let j = 0; j < 10; j++) {
    if (j === i) break;
    if (i + j > 12) break outer;
    if ((i * j) % 3 === 0) continue;
    total += i * j;
  }
}
console.log(total);
let k = 0;
let steps = 0;
while (k < 100) {
  k = k * 2 + 1;
  steps++;
  if (steps > 50) break;
}
console.log(k, steps);
let d = 10;
do {
  d -= 3;
} while (d > 0);
console.log(d);
let count = 0;
for (let i = 0; i < 20; i++) {
  if (i % 2 === 0 || i % 5 === 0) continue;
  if (i > 3 && i < 9) count += 10;
  count += 1;
}
console.log(count);
