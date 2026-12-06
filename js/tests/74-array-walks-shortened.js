// An array method that calls a function per item, over an array the
// function shortens: find, findIndex, findLast and findLastIndex read
// every place up to the length they began with, a place taken away read as
// undefined; reduce and reduceRight skip a place taken away. (`map` over a
// shortened array leaves holes, which the VM stops at by name:
// refused/map-shortened.js.)

const g = [5, 6, 7];
console.log(g.findIndex((x, i) => { if (i === 0) g.pop(); return x === undefined; }));
const f = [5, 6, 7];
const seen = [];
console.log(f.find((x, i) => { if (i === 0) f.pop(); seen.push(x); return false; }), seen);
const fl = [5, 6, 7, 8];
const backSeen = [];
console.log(fl.findLast((x, i) => { if (i === 3) fl.splice(0, 3); backSeen.push(x); return false; }), backSeen);
const fli = [5, 6, 7, 8];
console.log(fli.findLastIndex((x, i) => { if (i === 3) fli.splice(0, 3); return x === undefined; }));

// reduceRight skips the places taken away; reduce stops at the new end.
const r = [1, 2, 3, 4, 5];
console.log(r.reduceRight((s, x, i) => { if (i === 3) { r.pop(); r.pop(); r.pop(); r.pop(); } return s + "," + x + "@" + i; }));
const rr = [1, 2, 3, 4, 5];
console.log(rr.reduceRight((s, x, i) => { if (i === 4) rr.splice(1, 2); return s + "," + x + "@" + i; }, "start"));
const rf = [1, 2, 3, 4, 5];
console.log(rf.reduce((s, x, i) => { if (i === 0) { rf.pop(); rf.pop(); } return s + "," + x + "@" + i; }, "start"));

// map over an array that grows or keeps its length answers that length.
const m = [1, 2, 3];
console.log(m.map((x) => { m.push(0); return x * 2; }), m.length);
