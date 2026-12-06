// A versioned loop that makes object literals: an array held as a value
// (in an object) is read in a loop that Versioning places twice, and the
// loop carries a tag object from one pass to the next, so every read of
// the tag may see either literal or the one made before the loop
// (merged). The facts (x86/roc/Facts.roc's `allocations`) must say so of
// the fast copy's literals too, which the escape walk never reaches in the
// bytecode: each takes its generic twin's outcome.
function tagged(st) {
  const a = st.a;
  let tag = { k: 0 };
  let s = 0;
  let i = 0;
  while (i < a.length) {
    if (tag.k === 1) s = s + a[i];
    tag = a[i] > 2 ? { k: 1 } : { k: 2 };
    i = i + 1;
  }
  return s;
}

console.log(tagged({ a: [1, 3, 5, 2, 7] }));
