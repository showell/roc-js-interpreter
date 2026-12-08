// Walks Unrolling.roc must leave loops: each array's length may differ
// from its literal's count where it is walked, so an unroll would read too
// few items or too many. Each must print what node prints.

function sum(xs) {
  let s = 0;
  for (const x of xs) s = s + x;
  return s;
}

function grow(ys) {
  ys.push(100);
  return 0;
}

// Pushed to where it is made.
function pushed() {
  const xs = [1, 2, 3];
  xs.push(4);
  return sum(xs);
}

// Passed to a function that pushes.
function callee_pushes() {
  const xs = [1, 2, 3];
  grow(xs);
  return sum(xs);
}

// Pushed through another name.
function alias() {
  const xs = [1, 2, 3];
  const ys = xs;
  ys.push(9);
  return sum(xs);
}

// An item stored at the end, and one popped (js-x86 refuses a length set
// and holes).
function stored() {
  const xs = [1, 2];
  xs[2] = 5;
  const zs = [1, 2, 3];
  zs.pop();
  let n = 0;
  for (const x of xs) n = n + 1;
  return n * 100 + sum(zs);
}

// Captured by a closure that pushes.
function captured() {
  const xs = [1, 2];
  const add = () => xs.push(3);
  add();
  return sum(xs);
}

// The walking function given two lengths, and lost as a value.
function lengths() {
  return sum([1, 2]) * 100 + sum([1, 2, 3]);
}

function apply(h) {
  return h([5, 5, 5, 5]);
}

function lost() {
  return sum([1, 2]) + apply(sum);
}

// A spread, and a length past the cap.
function spread() {
  const more = [3, 4];
  const xs = [1, 2, ...more];
  let s = 0;
  for (const x of xs) s = s + x;
  return s;
}

function long() {
  const xs = [1, 2, 3, 4, 5, 6, 7, 8, 9];
  let s = 0;
  for (const x of xs) s = s + x;
  return s;
}

console.log(pushed(), callee_pushes(), alias(), stored());
console.log(captured(), lengths(), lost(), spread(), long());
