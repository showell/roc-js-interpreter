// Writes to each kind of field, `+=`, `++` and `--` either way round, and
// an assignment's value.
const o = { n: 1, ok: false, s: "a", a: [1], p: { q: 0 } };
o.n = o.n + 41;
o.ok = !o.ok;
o.s = o.s + "b";
o.s += "c";
o.a = [5, 6];
o.a.push(7);
o.a[0] = 9;
o.p = { q: 10 };
o.p.q += 5;
console.log(o.n, o.ok ? "ok" : "not ok", o.s, o.a.length, o.a[0], o.a[2], o.p.q);
console.log(o.n++, o.n, ++o.n, o.n--, --o.n);
let total = 0;
for (let i = 0; i < 10; i++) {
  o.n += i;
  total = total + (o.p.q = i * 2);
}
console.log(o.n, total, o.p.q);
const counts = { hits: 0, misses: 0 };
for (let i = 0; i < 100; i++) {
  if (i % 3 === 0) counts.hits++;
  else counts.misses += 1;
}
console.log(counts.hits, counts.misses);
