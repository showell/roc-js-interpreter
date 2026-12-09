// Integers: whole numbers the compiler keeps as integers (x86/README.md,
// "An integer kind"), and the places where one meets a double, each held
// to node's output.

// A counter, an index and a sum of items.
function counted() {
  const a = [3, 1, 4, 1, 5, 9, 2, 6];
  let sum = 0;
  for (let i = 0; i < a.length; i++) sum = sum + a[i];
  let j = 0;
  while (j < 8) {
    a[j] = a[j] * 2;
    j = j + 1;
  }
  console.log(sum, a, j);
}

// Near 2^53: literals at the edge, sums that pass it (doubles round there),
// and a counter stepped past it.
function edges() {
  let top = 9007199254740991;
  let next = top + 1;
  let past = next + 1;
  let again = past + 3;
  console.log(top, next, past === next, again - top, again - next);
  let low = -9007199254740991;
  console.log(low - 1, low - 2 === low - 1, low + top);
  let k = 9007199254740990;
  for (let n = 0; n < 3; n++) k = k + 1;
  console.log(k - top, k === next);
  let doubled = 1;
  for (let n = 0; n < 60; n++) doubled = doubled * 2;
  console.log(doubled / 1099511627776, doubled - 1 === doubled);
  console.log(3 * 3000000000000000, 94906265 * 94906265, 94906267 * 94906267 - top);
}

// -0: a product with a negative factor and 0, a difference, a negative
// literal's zero.
function zeros() {
  let zero = 0;
  let minus = -1;
  const product = zero * minus;
  console.log(product, 1 / product);
  let five = 5;
  const difference = five - 5;
  console.log(difference, 1 / difference);
  let m = -0;
  console.log(m, 1 / m);
  let i = 0;
  i = i * -3;
  console.log(1 / i);
}

// NaN and Infinity reach integers' places as doubles.
function specials() {
  let i = 0;
  const a = [10, 20, 30];
  i = i + NaN;
  console.log(i, a[0]);
  let j = 2;
  j = j + Infinity;
  console.log(j, j > 5);
  let k = 1;
  k = k / 0;
  console.log(k, -k);
}

// Division and remainder of integers: fractions, floors and signs.
function division() {
  let seven = 7;
  let two = 2;
  console.log(seven / two * 2, Math.floor(seven / two), seven % two, -seven % two);
  let n = 0;
  for (let i = 0; i < 10; i++) n = n + (i % 3);
  console.log(n, 10 / 4 * 4, 0 / 5, -0 / 5, 1 / (0 / -5));
}

// An integer and a double meeting where two ways join, and in a loop.
function meetings(flag) {
  let x = 1;
  if (flag) x = 1.5;
  console.log(x * 2, x * 4 + 2);
  let y = 0;
  for (let i = 0; i < 4; i++) y = y + 0.25;
  console.log(y * 4);
  let z = 3;
  const w = flag ? z : 0.5;
  console.log(w * 2);
  let c = 0;
  for (let i = 0; i < 5; i++) c = i > 2 ? 0.5 : c + 1;
  console.log(c * 2);
}

counted();
edges();
zeros();
specials();
division();
meetings(true);
meetings(false);
