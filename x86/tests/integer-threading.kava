// Jump threading of a known equality (x86/roc/EqualityThreading.roc): a
// jump taken because `x === k` is false, landing on the same test, goes on
// to that test's false way. So the Nibble machine's step, whose second
// `op === 2` is reached from the first one's false way and from
// `run === 0`'s, reaches `run - 1` only from the way that knows `run !== 0`,
// and `run` stays an Integer of at least 0. The near misses keep both tests:
// another constant, another slot, a write between, and a jump that lands
// on the first test's own `JumpIfFalse` with another value (a conditional's
// arm). Each must give what node gives.
function step(run, op) {
  if (run > 3) return run;
  if (op === 1 && run === 0) return 4;
  if (op === 2 && run === 0) return 5;
  if (op === 2) return run - 1;
  if (op === 3) return run % 2;
  return run;
}

function machine(ops, input) {
  let run = input;
  for (const op of ops) run = step(run, op);
  return run;
}

// The same shape in one function: an `else if` of the same test.
function decrements(ops) {
  const w = [1.5, 2.5];
  let t = 0;
  let i = 0;
  for (const op of ops) {
    if (op === 2 && i === 0) t = t + 100;
    else if (op === 2) t = t + w[(i - 1) % 2];
    i = i + 1;
  }
  return t;
}

// Near misses: the second test is another constant, another slot, or
// comes after a write to the slot it reads.
function near(ops) {
  let other = 0;
  let slot = 0;
  let written = 0;
  let i = 0;
  for (const op of ops) {
    const twin = op;
    if (op === 2 && i === 0) other = other + 100;
    else if (op === 3) other = other + (i - 1) % 2;
    if (op === 2 && i === 0) slot = slot + 100;
    else if (twin === 2) slot = slot + (i - 1) % 2;
    let o = op;
    if (o === 2 && i === 0) written = written + 100;
    o = o + (i % 2);
    if (o === 2) written = written + (i - 1) % 3;
    i = i + 1;
  }
  return [other, slot, written];
}

// A jump that lands on the first test's `JumpIfFalse` with a conditional's
// other arm: a false `flag` with `x === 1` true must still reach the second
// test and take it.
function landed(xs, flags) {
  let first = 0;
  let second = 0;
  for (let i = 0; i < xs.length; i++) {
    const x = xs[i];
    if (flags[i] ? x === 7 : x === 1) first = first + 1;
    else if (x === 1) second = second + 1;
  }
  return [first, second];
}

function main() {
  let accepted = 0;
  let total = 0;
  for (let program = 0; program < 256; program++) {
    const ops = [(program >> 6) & 3, (program >> 4) & 3, (program >> 2) & 3, program & 3];
    for (let input = 0; input < 4; input++) {
      const run = machine(ops, input);
      if (run === 4) accepted = accepted + 1;
      total = total + run;
    }
  }
  console.log(accepted, total);
  console.log(decrements([2, 2, 1, 2, 2, 0, 2]), decrements([0, 2, 2]));
  console.log(near([2, 3, 2, 3, 1, 2]), near([3, 3, 2]));
  console.log(landed([1, 1, 7, 2, 1], [true, false, true, true, false]));
}

main();
