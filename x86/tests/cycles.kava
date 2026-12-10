// A value met inside its own walk: join writes it as the empty text (as
// V8 joins a cycle), and console.log as node's [Circular *n] after
// <ref *n> (Runtime's "THE WALKS UNDER WAY").
console.log("first line, written before any cycle");

// join and String of a cyclic array
const b = [1];
b.push(b);
console.log(b.join("-"));
console.log(String(b));
console.log(`${b}`, b + "!");
const outer = [1, [2]];
outer[1].push(outer);
console.log(outer.join(";"), String(outer));
// the same array twice, not a cycle
const twice = [7, 8];
console.log([twice, twice].join("|"), [[twice], twice].join(","));
console.log([1, [2, [3, [4]]]].join("-"));

// console.log of cyclic objects and arrays
const a = { n: 1 };
a.self = a;
console.log(a);
const arr = [1, 2];
arr.push(arr);
console.log(arr);
const p = { name: "p" };
const q = { name: "q", p };
p.q = q;
console.log(p);
console.log([p, q]);
const two = { left: {}, right: {} };
two.left.up = two;
two.right.up = two;
two.left.self = two.left;
console.log(two);
console.log({ twice: [twice, twice], same: twice });
const m = new Map();
m.set("self", m);
console.log(m);
const s = new Set([1]);
s.add(s);
console.log(s);
console.log(a, arr);
const deep = { k: { k: { k: {} } } };
deep.k.k.k.k = deep;
console.log(deep);
const wide = { aaaaaaaaaaaaaaaa: 1, bbbbbbbbbbbbbbbb: 2, cccccccccccccccc: 3, dd: 4 };
wide.e = wide;
console.log(wide);
const wide2 = { aaaaaaaaaaaaaaaa: 1, bbbbbbbbbbbbbbbb: 2, cccccccccccccccc: 3, d: 4 };
wide2.e = wide2;
console.log(wide2);
// `<ref *1>` counts in the line's width, without its space: node writes
// the first on one line and the second one key a line.
const fits = { k: "x".repeat(36) };
fits.e = fits;
console.log(fits);
const over = { k: "x".repeat(37) };
over.e = over;
console.log(over);
console.log("last line");
