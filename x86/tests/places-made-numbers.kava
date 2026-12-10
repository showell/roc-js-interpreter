// Places given to `substring` and `splice` (start and count) that are not
// numbers: each is made a number as node makes it (ToNumber: a string by
// its digits, null 0, a boolean 0 or 1, undefined NaN, so 0 as a place), as
// `slice` and `charAt` make theirs (x86/tests/odd-places.kava). x86 once
// stopped on each by name. A search from such a place is
// kava/tests/searches-from-a-position.kava's.
for (const p of ["1", "-1", null, true, false, undefined, " 2 ", ""]) {
  const d = [1, 2, 3, 4];
  const gone = d.splice(p, "2");
  console.log("[" + p + "]", "abcd".substring(p, 4), "abcd".substring(1, p), gone, d);
}
console.log([NaN, 1].includes(NaN), "abc".substring(Infinity, "1"));
const e = [1, 2, 3];
console.log(e.splice("x", e.length), e, [1, 2, 3].splice(1, true), [1, 2, 3].splice(false, null));
// Text that is no number at all is NaN, so a place of 0, for each method
// (the stale register x86 once kept for it in a search from a position is
// guarded by kava/tests/searches-from-a-position.kava).
const d = [1, 2, 3, 4];
console.log("abcd".substring("x", "y"), "abcd".substring(1, "q"), d.splice("abc", "2"), d, [1, 2, 3].slice("q", 3), "abc".charAt("z"), "abc".charCodeAt("z"));
