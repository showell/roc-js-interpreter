// Loops whose arrays' lengths and items' addresses are read once, at the
// loop's entry, and loops that keep reading them from the array: a grid's
// corners walked in nested loops (a `divTrunc` and a `%` inside, a `break`),
// a `while` summing numbers to `.length`, and three loops the proof refuses
// (a push onto the array read, a push through a second name for it, a call).
function corners(cells, width) {
  let count = 0;
  for (let i = 0; i < cells.length; i++) {
    if (cells[i]) {
      const row = Math.trunc(i / width);
      const left = i % width;
      for (let side = 1; side < width; side++) {
        if (left + side >= width) break;
        const below = (row + side) * width + left;
        if (below + side < cells.length && cells[row * width + left + side] && cells[below] && cells[below + side]) count++;
      }
    }
  }
  return count;
}
function total(xs) {
  let sum = 0;
  let k = 0;
  while (k < xs.length) {
    sum += xs[k] * 2;
    k++;
  }
  return sum;
}
function grown(ys) {
  let k = 0;
  while (k < ys.length && k < 20) {
    ys.push(ys[k] + 1);
    k++;
  }
  return ys.length;
}
function aliased(ys) {
  const zs = ys;
  let sum = 0;
  for (let k = 0; k < 6; k++) {
    sum = sum + ys[k];
    zs.push(10);
  }
  return sum;
}
function double(x) {
  return x * 2;
}
function called(ys) {
  let sum = 0;
  for (let k = 0; k < ys.length; k++) sum = sum + double(ys[k]);
  return sum;
}
const grid = [true, true, true, false, true, true, true, false, true, true, true, true, false, true, true, true];
const none = [];
console.log(corners(grid, 4), corners([true, true, true, true], 2), corners(none, 3));
const empty = [];
console.log(total([1.5, 2, -3]), total(empty));
const ys = [1, 2, 3];
console.log(grown(ys), ys[3], ys[19]);
const ws = [5];
console.log(aliased(ws), ws.length);
console.log(called([1, 2, 3, 4]));
