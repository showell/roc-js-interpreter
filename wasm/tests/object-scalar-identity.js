// An object whose identity is asked (`===`) keeps its allocation: its
// literal is `Local` in js-x86's facts, since a comparison hands the value
// to nothing, but two names of one object are one only on the heap.
function same(n) {
  const a = { v: n };
  const b = a;
  const c = { v: n };
  let found = 0;
  if (a === b) found = found + 1;
  if (a === c) found = found + 10;
  return a.v + b.v + c.v + found;
}

let t = 0;
for (let i = 0; i < 4; i++) t = t + same(i);
console.log(t);
