// Places given to `substring`, `indexOf` and `includes` (fromIndex) and
// `splice` (start and count) that are not numbers: each is made a number
// as node makes it (ToNumber: a string by its digits, null 0, a boolean 0
// or 1, undefined NaN, so 0 as a place), as `slice` and `charAt` make
// theirs (x86/tests/odd-places.js). x86 once stopped on each by name.
for (const p of ["1", "-1", null, true, false, undefined, " 2 ", ""]) {
  const d = [1, 2, 3, 4];
  const gone = d.splice(p, "2");
  console.log("[" + p + "]", "abcd".substring(p), "abcd".substring(1, p), gone, d);
  console.log([1, 2, 1, 2].indexOf(1, p), [1, 2, 1, 2].includes(1, p), "abab".indexOf("a", p), "abab".includes("a", p));
}
console.log([NaN, 1].includes(NaN, "0"), [1, 2, 3].indexOf(3, Infinity), "abc".substring(Infinity, "1"));
const e = [1, 2, 3];
console.log(e.splice("x"), e, [1, 2, 3].splice(1, true), [1, 2, 3].splice(false, null));
// Text that is no number at all is NaN, so a place of 0, for each method
// (x86 once kept a stale register for it in indexOf and includes).
const d = [1, 2, 3, 4];
console.log([1, 2, 3].indexOf(1, "abc"), [1, 2, 3].includes(1, "abc"), "abc".indexOf("a", "q"), "abc".includes("a", "q"));
console.log("abcd".substring("x", "y"), "abcd".substring(1, "q"), d.splice("abc", "2"), d, [1, 2, 3].slice("q"), "abc".charAt("z"), "abc".charCodeAt("z"));
