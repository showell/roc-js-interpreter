// Arrays of objects of one shape: made empty and pushed to, a literal of
// them, read by index and walked, written in place, passed to functions and
// returned, nested in an object, and grown past their first room.
function point(x, y) {
  return { x: x, y: y };
}

function moved(p, d) {
  return { x: p.x + d, y: p.y - d };
}

function total(ps) {
  let s = 0;
  for (const p of ps) s = s + p.x * 10 + p.y;
  return s;
}

function shifted(ps, d) {
  const out = [];
  for (let i = 0; i < ps.length; i++) out.push(moved(ps[i], d));
  return out;
}

const ps = [];
for (let i = 0; i < 11; i++) ps.push(point(i, i * i));
console.log(ps.length, ps[0].x, ps[10].y, total(ps));
ps[3] = point(-1, -2);
ps[ps.length] = point(100, 200);
console.log(ps.length, ps[3].x, ps[3].y, ps[11].x, total(ps));
const qs = shifted(ps, 0.5);
console.log(qs.length, qs[11].x, qs[11].y, total(qs));
const pair = [point(1, 2), point(3, 4)];
pair[0].x = 9;
console.log(pair[0].x, pair[1].y, pair[0] === pair[1], pair[0] === pair[0]);
const scene = { name: "s", points: pair, count: 2 };
scene.points.push(point(5, 6));
console.log(scene.points.length, scene.points[2].y, pair.length);
let last = 0;
for (let i = 0; i < scene.points.length; i++) {
  const p = scene.points[i];
  last = p.x;
}
console.log(last);
