// Functions calling each other, ahead of their declarations, and a
// recursion through two of them.
function square(x) {
  return x * x;
}
function hypotenuse_squared(a, b) {
  return square(a) + square(b);
}
function is_even(n) {
  if (n === 0) return 1;
  return is_odd(n - 1);
}
function is_odd(n) {
  if (n === 0) return 0;
  return is_even(n - 1);
}
function mean(a, b, c) {
  return (a + b + c) / 3;
}
console.log(hypotenuse_squared(3, 4));
console.log(is_even(10), is_odd(7), is_even(7));
console.log(mean(1, 2, 4));
console.log(triple(14));
function triple(x) {
  return 3 * x;
}
