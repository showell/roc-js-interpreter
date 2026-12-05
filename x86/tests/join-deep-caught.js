// A join nested past the stack's room throws node's RangeError, which a
// `try` catches; the walks under way are cleared by the throw, so later
// joins and console.log see no stale cycle.
let a = [];
for (let i = 0; i < 10000; i++) a = [a];
const b = [1];
b.push(b);
try { console.log(a.join("-").length); } catch (e) { console.log(e.name, e.message); }
console.log(b.join("-"), [b, b].join("+"));
const o = { x: 1 };
o.o = o;
console.log(o, [o, o]);
