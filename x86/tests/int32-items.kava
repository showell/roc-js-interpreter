// Written for parked/x86-intarrays (x86/SPECIALIZATION.md, "Parked: Int32
// items stored as integers"), where an Int32 array's items are kept as
// integers. Every way an Int32 array is read, written, grown, shrunk,
// widened and handed to the runtime must still give node's lines.

const edges = [-2147483648, -2147483647, -1, 0, 1, 2147483646, 2147483647];

// Read, written, pushed and popped in place.
const a = [5, -7, 0, 2147483647, -2147483648];
a[1] = a[1] * 2;
a.push(9);
a.push(-2147483648);
console.log(a, a.length, a[0] + a[3], a[4] - 1);
console.log(a.pop(), a.pop(), a.length, a[a.length - 1]);
let total = 0;
for (let i = 0; i < a.length; i++) total = total + a[i];
console.log("total", total);

// The edges of 32 bits, each read back and stepped past them.
const e = [...edges];
for (let i = 0; i < e.length; i++) e[i] = e[i];
console.log(e, e[0] - 1, e[6] + 1);
let steps = [];
for (const x of edges) steps.push(x + 1);
console.log(steps);

// Spliced, shifted, unshifted, reversed and sorted.
const s = [1, 2, 3, 4, 5, 6];
console.log(s.splice(1, 2), s);
s.push(20);
s.push(30);
s.push(40);
console.log(s.shift(), s.unshift(-2), s.unshift(-1), s);
console.log(s.reverse(), s.sort((x, y) => x - y), [3, 1, 2].sort((x, y) => y - x));

// Escapes to generic code: printing, join, searches, spreads, Maps, Sets.
const t = [3, 1, 4, 1, 5, 9, 2, 6];
console.log(t.join("-"), String(t), `${t}`, t.indexOf(5), t.includes(9), t.lastIndexOf(1));
const copied = [...t];
let most = copied[0];
let least = copied[0];
for (const v of copied) {
  most = Math.max(most, v);
  least = Math.min(least, v);
}
console.log([...t, 7], [0, ...t], most, least, t.concat([8]).concat([10]));
const m = new Map();
m.set("t", t);
m.set("u", [1, 2]);
console.log(m, m.get("t")[2], new Set([1, 2, 2, 3]), new Map([[1, 2], [3, 4]]));
const spread = { ...t };
const first = spread["0"];
const fourth = spread["3"];
const [p, q, ...rest] = t;
console.log(first, fourth, p, q, rest);
console.log(t.map((x) => x * 2), t.filter((x) => x > 2), t.reduce((x, y) => x + y, 0));
console.log(t.find((x) => x > 4), t.findIndex((x) => x > 4), t.some((x) => x > 8), t.every((x) => x > 0));
console.log(Array.from(t, (x) => x + 1), Array.of(1, 2), t.slice(2, 4), [...t.keys()], [...t.entries()][1]);

// Widened in place: to a fraction, to -0, past 32 bits, to NaN, to a string,
// to undefined and to an object; each is read back as itself.
const widen = (v) => {
  const w = [1, 2, 3];
  w[1] = v;
  w.push(4);
  return [w, w[0] + w[2], w[1]];
};
const halves = widen(2.5);
console.log(halves[0].length, halves[1], halves[2] * 4, halves[0][3], halves[0].indexOf(2.5));
console.log(widen(-0), widen(2147483648), widen(-2147483649), widen(NaN));
console.log(widen("s"), widen(undefined), widen({ k: 1 }), widen(null), widen(true));
console.log(1 / widen(-0)[2], 1 / widen(0)[2]);
const grown = [1, 2];
grown.push(0.5);
grown.push(3);
console.log(grown[2] * 2, grown[0] + grown[3], grown.length);
const pushed = [];
for (let i = 0; i < 20; i++) pushed.push(i % 3 === 0 ? -i : i);
pushed.push("end");
console.log(pushed.length, pushed[19], pushed[20], pushed.join(","));

// Built from values: a literal whose kind is found as it runs.
const make = (x, y) => [x, y, x + y];
console.log(make(1, 2), make(1.5, 2)[2] * 2, make("a", 1), make(2147483647, 1));
const nested = [[1, 2], [3, [4, 5]]];
nested[1][1][0] = -4;
console.log(nested, nested[1][1][0] + nested[0][1]);
