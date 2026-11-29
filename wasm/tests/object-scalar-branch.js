// An object that escapes on one branch only keeps its allocation on both:
// `maybe`'s literal is stored into an array when its value is a multiple
// of 3 and read in place otherwise, and `chosen`'s is returned past a test.
const kept = [];

function maybe(i) {
  const o = { v: i, w: i * 2 };
  if (i % 3 === 0) kept.push(o);
  return o.v + o.w;
}

function chosen(i) {
  const o = { v: i };
  if (i > 2) return o;
  return { v: -i };
}

let t = 0;
for (let i = 0; i < 10; i++) t = t + maybe(i) + chosen(i).v;
let w = 0;
for (const o of kept) w = w + o.w;
console.log(t, kept.length, w);
