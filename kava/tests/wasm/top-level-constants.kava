// Top-level variables that functions read and nothing changes, held to
// node: number literals, a computed number, a string, an array held in a
// const and pushed to through it, a const shadowed by a parameter, and a
// constant read by a function that another function calls.
const LIMIT = 5;
const TWICE = LIMIT * 2;
const NAME = "fourteen";
const PLACES = [1024, 256, 64, 16, 4, 1];
let started = 3;

function scaled(x) {
  return x * TWICE + started;
}

function shadowed(LIMIT) {
  return LIMIT + 1;
}

function sum_places() {
  let total = 0;
  for (const place of PLACES) total = total + place;
  return total;
}

function grown() {
  PLACES.push(LIMIT);
  return PLACES.length;
}

function outer(n) {
  if (n > LIMIT) return scaled(n);
  return n;
}

function named() {
  console.log(NAME + " has " + NAME.length + " letters");
}

console.log(scaled(1), shadowed(10), sum_places(), outer(2), outer(7));
console.log(grown(), sum_places(), PLACES[6], LIMIT, TWICE);
named();
