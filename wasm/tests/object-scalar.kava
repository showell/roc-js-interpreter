// Objects that never leave the function that made them (js-x86's escape
// facts prove their literals `Local`) are scalar replaced: each field a wasm
// local, the object never allocated. `point` is small enough to be put in
// line, so its literal is the loop's own; `area`'s and `q`'s are local to
// begin with. Fields of numbers, booleans and strings.
function area(w, h) {
  const r = { w: w, h: h };
  return r.w * r.h;
}

function point(x, y) {
  return { x: x, y: y };
}

let total = 0;
let names = "";
for (let i = 0; i < 100; i++) {
  const p = point(i, i + 1);
  const q = { x: p.x * 2, y: p.y - 0.5, on: i % 2 === 0, name: "q" };
  if (q.on) {
    total = total + q.x;
  } else {
    total = total + q.y;
  }
  if (i < 3) names = names + q.name + i;
  total = total + area(i, 3);
}
console.log(total, names);
