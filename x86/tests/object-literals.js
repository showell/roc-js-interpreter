// Object literals of known keys, which js-x86 builds in line (each key's
// entry stored straight in, x86/roc/ObjectLiterals.roc), beside those it
// builds by the general writes: duplicate keys, index keys, `__proto__`
// aside, spreads. Each is read back every way the subset has: by field, by
// a computed key, Object.keys, values and entries, a spread copy, printing,
// and keys added after, which grow the entries and, from 8 keys, hash them.
function show(label, o) {
  const ks = Object.keys(o);
  const seen = [];
  for (const [k, v] of Object.entries(o)) seen.push(k + "=" + v);
  console.log(label, ks.length, ks.join(","), Object.values(o).length, seen.join(" "));
  console.log(label, o);
}

// One to twenty keys: the record's 4 entries, then 8, 16 and 32.
const one = { a: 1 };
const two = { a: 1, b: 2 };
const three = { x: 15, y: -2, z: 3 };
const four = { x: 1, y: 2, z: 3, w: 4 };
const five = { a: 1, b: 2, c: 3, d: 4, e: 5 };
const eight = { a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7, h: 8 };
const nine = { a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7, h: 8, i: 9 };
const sixteen = {
  k0: 0, k1: 1, k2: 2, k3: 3, k4: 4, k5: 5, k6: 6, k7: 7,
  k8: 8, k9: 9, k10: 10, k11: 11, k12: 12, k13: 13, k14: 14, k15: 15,
};
const twenty = {
  k0: 0, k1: 1, k2: 2, k3: 3, k4: 4, k5: 5, k6: 6, k7: 7, k8: 8, k9: 9,
  k10: 10, k11: 11, k12: 12, k13: 13, k14: 14, k15: 15, k16: 16, k17: 17,
  k18: 18, k19: 19,
};
show("one", one);
show("two", two);
show("three", three);
show("four", four);
show("five", five);
show("eight", eight);
show("nine", nine);
show("sixteen", sixteen);
show("twenty", twenty);
console.log(one.a, two.b, three.z, four.w, five.e, eight.h, nine.i, nine.a);
console.log(sixteen.k15, sixteen.k0, sixteen["k9"], twenty.k19, twenty.k10, twenty.k0, twenty.nope);

// Keys added after a literal: the record's room filled, then grown, then
// hashed; an index key put first.
four.v = 5;
four.u = 6;
five.f = 6;
five.g = 7;
five.h = 8;
five.i = 9;
five.j = 10;
nine.j = 10;
nine[0] = "zero";
twenty.k20 = 20;
twenty.k5 = "five";
show("four+", four);
show("five+", five);
show("nine+", nine);
console.log(five.j, five.a, nine[0], nine.j, nine.e, twenty.k20, twenty.k5, Object.keys(twenty).length);

// A key written twice keeps its first place and its last value: the
// general writes.
const twice = { x: 1, y: 2, x: 3 };
const thrice = { p: "a", q: "b", p: "c", r: "d", p: "e" };
show("twice", twice);
show("thrice", thrice);
console.log(twice.x, thrice.p, thrice.r);

// Index keys go first, in order: the general writes.
const indexed = { b: 1, 2: "two", a: 3, 0: "zero", 10: "ten" };
const digits = { x: 1, "01": "not an index", 7: "seven" };
show("indexed", indexed);
show("digits", digits);
console.log(indexed[0], indexed[2], indexed["10"], digits["01"], digits[7]);

// Keys that are strings: spaces, the empty key, a digit inside.
const odd = { "a b": 1, "": 2, x0: 3, $: 4, _y: 5 };
show("odd", odd);
console.log(odd["a b"], odd[""], odd.x0, odd.$, odd._y);

// Values that allocate: strings made as it runs, arrays, nested literals,
// a literal inside a literal inside a call's argument.
function made(n) {
  const s = "s" + n;
  return {
    name: s + "!",
    items: [n, n + 1, [n * 2]],
    inner: { a: s, b: { c: n, d: [s, s + s] } },
    copy: { ...{ q: n } },
    last: s.length,
  };
}
const made_list = [];
for (let i = 0; i < 40; i++) made_list.push(made(i));
let total = 0;
for (const m of made_list) total += m.items[2][0] + m.inner.b.c + m.last + m.copy.q;
console.log(total, made_list[39].name, made_list[7].inner.b.d, made_list[3]);
show("made", made(5));

// Many small literals in a loop, as the Rocco race makes them, so the
// collector runs among them.
function add(a, b) {
  return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
}
function scale(v, s) {
  return { x: v.x * s, y: v.y * s, z: v.z * s, w: s };
}
let acc = { x: 0, y: 0, z: 0 };
for (let i = 0; i < 3000; i++) {
  const step = scale({ x: i, y: -i, z: 0.5 }, 0.25);
  acc = add(acc, step);
}
console.log(acc, scale(acc, 2));

// A value that throws: the half-made literal is dropped, and the next one
// is whole.
function boom(n) {
  if (n > 1) throw new Error("boom " + n);
  return n;
}
for (let n = 0; n < 4; n++) {
  try {
    const o = { a: "first", b: boom(n), c: "last" };
    show("whole " + n, o);
  } catch (e) {
    console.log("caught", e.message);
  }
}
try {
  const deep = { a: 1, b: { c: 2, d: boom(3), e: 4 }, f: 5 };
  console.log(deep);
} catch (e) {
  console.log("caught", e.message);
}

// A value with a jump in it, and a spread: the general writes.
function pick(flag) {
  return { a: flag ? "yes" : "no", b: flag && "and", c: 3 };
}
show("pick", pick(true));
show("pick", pick(false));
const spread = { a: 1, ...two, z: 26 };
show("spread", spread);

// A literal as an argument, an array's item and a method's receiver.
console.log(Object.keys({ m: 1, n: 2 }), [{ p: 1 }, { q: 2, r: 3 }], { s: [1, 2] }.s.length);
