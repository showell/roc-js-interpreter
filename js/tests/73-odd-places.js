// Places that are not whole numbers, given to `slice`, `splice`, `charAt`
// and `charCodeAt`: each is made whole as node makes it, cut toward zero,
// NaN 0, and an infinity or a number past 2^63 stays past every length;
// null, a boolean or a string of an index's digits is that number
// (x86 once read +Infinity as the start, and the VM's `charAt` gave "" for
// NaN and 2.9), and a negative number's square root is NaN (the VM's crashed).
const places = [Infinity, -Infinity, NaN, 1e300, -1e300, 2.9, -1.5, 1, -0, 9007199254740993];
for (const p of places) {
  const a = [1, 2, 3, 4];
  console.log(p, a.slice(p), a.slice(0, p), a.slice(p, 3), "abcd".slice(p), "abcd".slice(1, p));
  console.log("[" + "abcd".charAt(p) + "]", "abcd".charCodeAt(p));
  const b = [1, 2, 3, 4];
  const gone = b.splice(p);
  console.log(gone, b);
  const c = [1, 2, 3, 4];
  const cut = c.splice(1, p);
  console.log(cut, c);
}
console.log("abc".charAt(), "abc".charAt(undefined), "abc".charAt(-0.5), "abc".charCodeAt());
const roots = [-1, -0, 2, -Infinity, NaN, 0.25];
for (const x of roots) console.log(x, Math.sqrt(x));
console.log("abc".charAt("1"), "abc".charCodeAt("2"), "abcd".slice("1", "3"), "abcd".slice(null, true), [1, 2, 3].slice("1"));
console.log([1, 2, 3].slice(null), [1, 2, 3].indexOf(2, null), [1, [2, [3]]].flat(true), "abc".at(null));
console.log("abc".substring(null), [1, 2, 3].includes(1, null), "abc".indexOf("b", null), "abc".charAt(null), "abc".charCodeAt(true));
const nulled = [1, 2, 3];
console.log(nulled.splice(0, null), nulled);
