// stops: x86: the property `length` of an array, written, is not compiled yet
// A comparator that writes the array's length, a near miss of
// 71-sort-write-back.js: node writes the sorted items back ("3 1,2,3").
console.log("before");
const b = [3, 1, 2];
b.sort((x, y) => { b.length = 0; return x - y; });
console.log(b.length, b.join(","));
