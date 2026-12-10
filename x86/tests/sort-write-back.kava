// A comparator that changes the array it sorts, as V8 does it: the sort
// works on a copy of the items taken when it began, and writes the copy
// back to places 0 up to the length it began with (CopyWorkArrayToReceiver,
// array-sort.tq). Items a comparator pushes past that length stay; an array
// a comparator shortens grows back; a write into the array is overwritten.
const pushed = [4, 2, 3, 1];
let count = 0;
pushed.sort((x, y) => {
  if (count < 2) {
    pushed.push(100 + count);
    count++;
  }
  return x - y;
});
console.log(pushed.length, pushed.join(","));
const popped = [3, 1, 2];
popped.sort((x, y) => {
  popped.pop();
  return x - y;
});
console.log(popped.length, popped.join(","));
const emptied = [5, 4, 3, 2, 1, 0];
emptied.sort((x, y) => {
  while (emptied.length > 0) emptied.pop();
  emptied.push("s");
  return x - y;
});
console.log(emptied.length, emptied.join(","));
const written = [3, 1, 2, 5];
written.sort((x, y) => {
  written[0] = 99;
  return x - y;
});
console.log(written.join(","));
// `undefined` items written back after the rest, the pushed ones after them.
const mixed = [2.5, 1, undefined, 0];
mixed.sort((x, y) => {
  mixed.push("t");
  return x - y;
});
console.log(mixed.length, mixed.join(","));
// 64 items and more sort another way here; the write-back is the same.
const big = [];
for (let i = 0; i < 70; i++) big.push(70 - i);
let more = 0;
big.sort((x, y) => {
  if (more < 3) {
    big.push(-more);
    more++;
  }
  big.pop();
  return x - y;
});
console.log(big.length, big.slice(0, 3).join(","), big.slice(66, big.length).join(","));
