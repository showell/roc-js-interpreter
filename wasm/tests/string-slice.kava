// A string's `slice` of both ends (kava's one arity), each side of every edge:
// 0 and the end, past the end, negatives counted back and past the start,
// an end before its start, integers in a loop (kava takes an index only
// as an integer), and strings past ASCII sliced at each character.
const s = "abcdef";
const t = "aé日😀b";
console.log(s.slice(0, s.length), s.slice(5, s.length), s.slice(6, s.length), s.slice(7, s.length), s.slice(6, s.length).length);
console.log(s.slice(-1, s.length), s.slice(-6, s.length), s.slice(-7, s.length), s.slice(-5, s.length));
console.log(s.slice(1, 3), s.slice(3, 1), s.slice(2, 2), s.slice(0, 6), s.slice(0, 7), s.slice(0, 5));
console.log(s.slice(-3, -1), s.slice(-1, -3), s.slice(1, -1), s.slice(-7, 2), s.slice(0, -6), s.slice(0, -5));
let line = "";
for (let i = -8; i <= 8; i++) line = line + "[" + s.slice(i, s.length) + "|" + s.slice(i, -i) + "|" + s.slice(1, i) + "]";
console.log(line);
console.log(t.slice(0, 1), t.slice(1, 2), t.slice(2, 3), t.slice(3, 5), t.slice(5, t.length), t.slice(3, 5).length);
console.log(t.slice(1, 3), t.slice(-1, t.length), t.slice(-3, t.length), t.slice(-3, t.length).length, t.slice(0, -1), t.slice(1, t.length).length);
console.log(t.slice(0, t.length), t.slice(6, t.length), t.slice(6, t.length).length, t.slice(-9, t.length), t.slice(5, 3));
console.log("".slice(0, "".length), "".slice(-1, 1).length, s.slice(1, 5).slice(1, -1), s.slice(2, s.length) === "cdef");
