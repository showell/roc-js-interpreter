// `i64[]`s laid out as words that functions return (the review's shapes
// of 2026-12-08): a literal returned, a typed parameter returned, a
// top-level arrow's answer, a recursive builder, and one of two arrays
// chosen by a conditional and returned.
function mk() {
  return [4, 5];
}
function id(a) {
  return a;
}
const made = () => [8, 9, 10];
function build(n) {
  if (n === 0) {
    const e = [];
    return e;
  }
  const r = build(n - 1);
  r.push(n * 1000000000000);
  return r;
}
function pick(c, a, b) {
  return c ? a : b;
}
function main() {
  const xs = mk();
  console.log(xs[1], xs.length);
  const ys = id(xs);
  ys.push(6);
  console.log(ys[2], xs.length);
  const zs = made();
  console.log(zs[2], zs.length);
  const b = build(40);
  console.log(b.length, b[0], b[39]);
  const h = pick(b.length > 100, b, id([7, 8, 9]));
  h.push(10);
  console.log(h[3], h.length);
}
main();
