// Each array method that calls a function per item walks to the length it
// started with, and skips the places its function took away (the spec's
// walk; RuntimeBuilders.walk_bound_items), over arrays that grow, shrink
// and stay as they are.

// map
const g = [1, 2, 3];
console.log(g.map((x) => { g.push(x * 10); return x + 1; }), g);
const u = [1, 2, 3];
console.log(u.map((x, i, a) => x + i + a.length));

// filter
const fg = [1, 2, 3];
console.log(fg.filter((x) => { if (fg.length < 6) fg.push(x); return true; }), fg.length);
const fs = [1, 2, 3, 4, 5];
console.log(fs.filter((x) => { fs.pop(); return true; }), fs);
console.log([1, 2, 3, 4].filter((x) => x % 2 === 0));

// forEach
const eg = [1, 2, 3];
let calls = 0;
eg.forEach((x) => { calls++; if (eg.length < 10) eg.push(x); });
console.log(calls, eg.length);
const es = [1, 2, 3, 4, 5];
const seen = [];
es.forEach((x) => { seen.push(x); es.pop(); });
console.log(seen, es);
const ez = [5, 6];
ez.forEach((x) => { ez.splice(0, 2); seen.push(x); });
console.log(seen, ez);

// reduce
const rg = [1, 2, 3];
console.log(rg.reduce((s, x) => { if (rg.length < 10) rg.push(x); return s + x; }, 0), rg.length);
const rs = [1, 2, 3, 4, 5];
console.log(rs.reduce((s, x) => { rs.pop(); return s + x; }, 0), rs);
const rn = [1, 2, 3, 4];
console.log(rn.reduce((s, x) => { rn.pop(); return s + x; }, 0), rn);
console.log([1, 2, 3].reduce((s, x) => s + x, 0));

// some and every
const sg = [1, 2, 3];
console.log(sg.some((x) => { sg.push(9); return x > 5; }), sg.length);
const ss = [1, 2, 3, 4];
const someSeen = [];
console.log(ss.some((x) => { someSeen.push(x); ss.pop(); return x > 3; }), someSeen);
const vg = [1, 2, 3];
console.log(vg.every((x) => { vg.push(0); return x > 0; }), vg.length);
const vs = [1, 2, 3, 4];
console.log(vs.every((x) => { vs.pop(); return x > 0; }), vs);

// find and findIndex visit the missing places as undefined
const ff = [1, 2, 3, 4];
const findSeen = [];
console.log(ff.find((x) => { findSeen.push(x); ff.pop(); return false; }), findSeen);
const fig = [1, 2];
console.log(fig.findIndex((x) => { fig.push(7); return x === 7; }), fig.length);
