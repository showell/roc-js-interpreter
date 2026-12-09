// lowering_work's program whose versioned program the lowering refuses
// (x86/lowering_work.shale, SMALL): the item `a[i]` goes into an array
// literal and is read back as an object, a way Versioning's
// `has_object_item` doesn't follow, so `a` is guarded, its item is an
// Integer in the fast copy, and `.x` of it is refused.
function f(a) {
  let s = 0;
  for (let i = 0; i < a.length; i++) {
    const p = [a[i]];
    s = s + p[0].x;
  }
  return s;
}
console.log(f([{ x: 1 }, { x: 2 }]));
