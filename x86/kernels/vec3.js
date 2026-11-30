// vec3.js: Rocco's hot field reads (x86/rocco/rocco.js), N times: vec3Dot
// and vec3Cross over two small objects made by literals, each reading every
// field of both, and vec3Add of the cross into a running sum. Every read is
// of a parameter, in a function with no loop. Every component is a multiple
// of 1/32 and every sum below 2^45, so the sums are exact, and the checksum,
// the total times 8, is a whole number (N is a multiple of 4). vec3.roc is
// its twin.
const N = 2000000;

function vec3Add(a, b) {
  return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
}

function vec3Dot(a, b) {
  return a.x * b.x + a.y * b.y + a.z * b.z;
}

function vec3Cross(a, b) {
  return {
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x,
  };
}

function main() {
  const a = { x: 0.5, y: 0.25, z: 0.125 };
  const b = { x: 0.25, y: 0.5, z: 1 };
  let sum = { x: 0, y: 0, z: 0 };
  let d = 0;
  for (let i = 0; i < N; i++) {
    d = d + vec3Dot(a, b);
    sum = vec3Add(sum, vec3Cross(a, b));
  }
  console.log((d + sum.x + sum.y + sum.z) * 8);
}

main();
