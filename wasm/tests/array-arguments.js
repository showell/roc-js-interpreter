// Arrays passed to functions and returned, and a function that answers
// a boolean: the shapes fourteen.js calls with.
function sum(items) {
  let t = 0;
  for (const x of items) t = t + x;
  return t;
}
function has(items, wanted) {
  for (let i = 0; i < items.length; i++) {
    if (items[i] === wanted) return true;
  }
  return false;
}
function filled(items, count) {
  for (let i = 0; i < count; i++) items.push(i);
  return items;
}
function scale(items, k) {
  for (let i = 0; i < items.length; i++) items[i] = items[i] * k;
  return items.length;
}
function main() {
  const places = [1024, 256, 64, 16, 4, 1];
  console.log(sum(places), has(places, 64) ? "has 64" : "no 64", has(places, 65) ? "has 65" : "no 65");
  const made = filled([], 10);
  console.log(made.length, sum(made), sum(filled(made, 3)));
  console.log(scale(places, 0.5), places[0], places[5]);
  if (has(made, 9)) console.log("found 9");
}
main();
