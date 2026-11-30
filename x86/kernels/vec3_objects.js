// vec3_objects.js: small records built and read in a loop, as rocco's hot
// functions build them: vec3Add and vec3Scale each return a new object
// of three fields, chained, and the loop reads one sum's fields. Object
// literals, constructor inlining and the allocation path (Heap.roc).
// vec3_objects.roc is its twin.
const N = 5000000;

function vec3Add(a, b) {
  return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
}

function vec3Scale(a, s) {
  return { x: a.x * s, y: a.y * s, z: a.z * s };
}

function main() {
  const v = { x: 1, y: 2, z: 3 };
  let sum = 0;
  for (let i = 0; i < N; i++) {
    const w = { x: i % 7, y: i % 5, z: i % 3 };
    const r = vec3Add(v, vec3Scale(w, 2));
    sum = (sum + r.x + r.y + r.z) % 1000003;
  }
  console.log(sum);
}

main();
