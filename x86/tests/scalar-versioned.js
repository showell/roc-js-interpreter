// A scalar replaced literal (x86/roc/ScalarSites.roc) in a loop that
// Versioning places twice: an array held in an object, read in the loop
// as whole numbers of 32 bits in the fast copy. The literal's fields are
// slots, so the fast copy renames them and each side exit (a fraction, a
// read past the end) copies them back into the generic copy,
// which guardsflip takes at every eighth test. Every line must be node's.
function weighted(st, extra) {
  const a = st.a;
  let t = 0;
  let i = 0;
  while (i < extra) {
    const p = { v: a[i], w: i, seen: 0 };
    p.seen = p.seen + 1;
    if (p.v === undefined) t = t + 1000;
    else t = t + p.v * p.w + p.seen;
    i = i + 1;
  }
  return t;
}

console.log(weighted({ a: [1, 2, 3, 4, 5] }, 5));
console.log(weighted({ a: [1, 2.5, 3] }, 3));
console.log(weighted({ a: [1, 2, 3] }, 5));
console.log(weighted({ a: [7, -0, 2147483647, 9] }, 4));
