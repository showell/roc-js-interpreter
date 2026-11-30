// scalar-objects.js: objects ScalarObjects.roc replaces by slots, and the
// ones it must leave alone, each printed.
function add(a, b) {
  return { x: a.x + b.x, y: a.y + b.y };
}

function scale(a, s) {
  return { x: a.x * s, y: a.y * s };
}

function main() {
  const base = { x: 1, y: 2 };
  let sum = 0;
  for (let i = 0; i < 4; i++) {
    // Replaced: each literal kept in slots and read by its keys.
    const w = { x: i, y: i + 1 };
    const r = add(base, scale(w, 3));
    // A swap reads the old keys while the new literal is built.
    let s = { x: r.x, y: r.y };
    s = { x: s.y, y: s.x };
    // A copy, then the source set again: the copy keeps the old keys.
    let a = { x: i * 10, y: 0 };
    const b = a;
    a = { x: 7, y: 8 };
    sum = sum + r.x + r.y + s.x * 100 + b.x + a.x;
    // A key the literal doesn't have reads undefined.
    const m = { x: 1, y: 2 };
    console.log(m.z, s.x, s.y, b.x);
    // Identity, a call and a different order of keys keep their objects.
    const p = { x: 1, y: 2 };
    const q = p;
    console.log(p === q, q);
    let o = { x: 1, y: 2 };
    o = { y: 3, x: 4 };
    console.log(o.x, Object.keys(o).join(","));
  }
  console.log(sum);
}

main();
