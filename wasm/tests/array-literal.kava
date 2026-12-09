// Array literals of numbers: their length, items read and written by
// index, a write at the length that appends, and the empty array.
const a = [3, 1, 4, 1, 5];
console.log(a.length, a[0], a[4]);
a[2] = 9;
a[5] = 2.5;
console.log(a.length, a[2], a[5]);
const e = [];
console.log(e.length);
e[0] = -0;
console.log(e.length, e[0], e[-0]);
const b = [0.1 + 0.2, 1 / 0, -1 / 0, 0 / 0, 1e21];
console.log(b[0], b[1], b[2], b[3], b[4]);
let i = 1;
console.log(a[i + 1], a[a.length - 1]);
console.log(a === a ? "same" : "other", a !== b ? "other" : "same", a === b ? "same" : "other");
if (e) console.log("an array is truthy");
