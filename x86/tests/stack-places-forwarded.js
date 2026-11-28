// FrameValues (x86/roc/FrameValues.roc) loads a place from the home of its
// value: a slot copied onto the bytecode's stack is read from the slot, and
// the stack place's store goes. Each function here leans on one edge of
// that: copies in a straight run, a slot written again while its copy waits
// on the stack, a copy that waits across a label two ways reach, and copies
// in a guarded loop whose fast copy leaves by a side exit halfway. Every
// line must be node's.

// Straight runs: each operand is a slot pushed, then read back once the
// registers have gone to the other operands.
function straight(pool, base, i) {
  const a = pool[base + 2 * i];
  const b = pool[base + 2 * i + 1];
  const c = base * i + (a - b) * (base + i);
  return a * 10000 + b * 100 + c;
}

// The slot is written while its old value waits on the stack: `x + (x = y)`
// must add the old `x`, so its copy can't be read from the slot.
function rewritten(x, y) {
  let s = x;
  const t = s + (s = y) + s;
  let u = x;
  u = u * 3 + (u = u + 1) * 5 + u;
  return t * 1000 + u;
}

// A copy waits on the stack across a label two ways reach: the `?:` and the
// `||` join, and the value pushed before each must be the one read after.
function joins(flag, p, q) {
  const m = p + (flag ? q * 2 : q - 7);
  const n = q * (flag || p > 3 ? p : -p);
  const o = p - (q > 0 && flag ? p : q) * 3;
  return m * 10000 + n * 100 + o;
}

// A guarded loop over whole numbers whose fast copy leaves by a side exit
// when it meets a double, or reads past the end: what waits on the stack at
// the exit is carried over in the frame.
function walk(arr, base, n) {
  let t = 0;
  let j = 0;
  let i = 0;
  while (i < n) {
    const v = arr[base + i];
    if (v === undefined) {
      j = j + 1;
    } else {
      t = t + (v - base) * (i + 1) + j;
      arr[base + i] = v + i;
    }
    i = i + 1;
  }
  return t * 100 + j + arr[base];
}

const pool = [3, 1, 4, 1, 5, 9, 2, 6, 5, 3, 5, 8, 9, 7];
console.log(straight(pool, 0, 0), straight(pool, 2, 1), straight(pool, 4, 3));
console.log(rewritten(2, 9), rewritten(-4, 0.5), rewritten(7, 7));
console.log(joins(true, 5, 3), joins(false, 5, 3), joins(false, 2, -4), joins(true, 1, 0));
console.log(walk([1, 2, 3, 4, 5, 6], 1, 4), walk([1, 2, 3], 0, 6), walk([4, 5, 6.5, 7, 8], 0, 5));
console.log(walk([10, 20, 30, 40, 50, 60, 70, 80], 2, 5), walk([0], 0, 1), walk([], 0, 3));
