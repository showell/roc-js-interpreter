// A scalar replaced object's fields written after its literal: `=`, `+=`,
// `++` and `--` either way round, a boolean set on one branch, across a
// loop's trips; a fresh object each trip of another loop; and two literals
// that read each other's fields as they are made.
function walk(n) {
  const s = { x: 0, y: 1, done: false };
  for (let i = 0; i < n; i++) {
    s.x = s.x + i;
    s.y += s.x;
    let was = s.x++;
    ++s.y;
    s.y = s.y - was--;
    if (s.y > 1000) s.done = true;
  }
  console.log(s.x, s.y, s.done);
  return s.x;
}

let t = 0;
for (let k = 0; k < 5; k++) {
  const c = { n: k, twice: 0 };
  c.twice = c.n * 2;
  const d = { a: c.twice, b: c.n };
  const e = { a: d.b, b: d.a };
  t = t + c.twice + walk(k * 10) + e.a - e.b;
}
console.log(t);
