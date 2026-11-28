// call_loop.js: a function with a loop of its own, called in a loop, N
// times. Inlining declines the call: the callee isn't a leaf.
// call_loop.roc is its twin.
const N = 5000000;

function spin(x, k) {
  let s = x;
  for (let j = 0; j < 8; j++) s = (s * 31 + k + j) % 65536;
  return s;
}

function main() {
  let s = 0;
  for (let i = 0; i < N; i++) s = spin(s, i);
  console.log(s);
}

main();
