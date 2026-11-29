// Small objects made in a loop until the bump allocator's blocks, never
// freed, pass 40 MB: the memory doubles many times (wasm/roc/Strings.roc's
// `allocate`), past the 32 MiB where node 22's fast `fd_write` read a stale
// memory (wasm/host.mjs), and a line is printed before the growth and one
// after it.
function point(i) {
  return { x: i, y: i + 1, z: i + 2 };
}

console.log("before");
let sum = 0;
for (let i = 0; i < 400000; i++) {
  const p = point(i);
  sum = sum + p.x + p.y + p.z;
}
console.log("after", sum);
