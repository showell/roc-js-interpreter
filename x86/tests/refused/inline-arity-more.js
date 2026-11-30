// refused: the function `more`, instruction 18: a call with 3 arguments to 2 parameters
// A leaf called in a loop, which Inlining would put in line, with more
// arguments than its parameters, the third made for its push: as
// inline-arity-fewer.js, Inlining declines the site and the lowering
// refuses the call, never a crash.
function pair(a, b) {
  return b === undefined ? a : a + b;
}

function more(k, seen) {
  let t = 0;
  for (let i = 0; i < k; i = i + 1) {
    t = t + pair(i, 2, seen.push(i * 10));
  }
  return t;
}

const seen = [];
console.log(more(4, seen));
console.log(seen.length);
