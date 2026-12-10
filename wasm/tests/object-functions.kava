// Objects passed to functions and returned, `===` by identity, an object
// of many keys whose entries grow past 4, 8 and 16 (js-x86's capacities),
// and an object holding an object.
function bump(c) {
  c.count += 1;
  return c;
}
function made(x, y) {
  return { x: x, y: y, inner: { sum: x + y } };
}
function sum(st) {
  let t = 0;
  for (const v of st.items) t = t + v;
  return t + st.inner.sum;
}
function main() {
  const c = { count: 0 };
  const same = bump(bump(c));
  console.log(c.count, same === c ? "same" : "not", same !== c ? "not" : "same");
  const p = made(2, 3);
  const q = made(2, 3);
  console.log(p === q ? "same" : "not", p === p ? "same" : "not", p.inner.sum, q.x);
  const st = { items: [1, 2, 3], inner: p.inner };
  console.log(sum(st));
  p.inner.sum = 100;
  console.log(sum(st), st.inner === p.inner ? "shared" : "apart");
  const wide = { k0: 0, k1: 1, k2: 2, k3: 3, k4: 4, k5: 5, k6: 6, k7: 7, k8: 8, k9: 9, k10: 10, k11: 11, k12: 12, k13: 13, k14: 14, k15: 15, k16: 16, k17: 17, last: "end" };
  wide.k16 = wide.k16 * 2;
  console.log(wide.k0, wide.k3, wide.k4, wide.k8, wide.k15, wide.k16, wide.k17, wide.last);
}
main();
