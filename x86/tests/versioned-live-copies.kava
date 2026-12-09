// versioned: 4 loops, 136 instructions
// Versioned loops whose guards copy in only the slots live at the head, and
// whose exits copy back only those live where they leave to: a `const` of
// the loop's body is set before it is read, so it is dead at the head and
// past the exit. The near misses beside them: slots the loop sets before
// each read but that are read past its exits, and one live only on a side
// exit, where the fast copy leaves for the generic one mid-iteration. Every
// case runs both copies.

// The SAT race's shape: an inner loop entered at each trip of an outer one,
// its body's `const`s dead at its head and past its exit, `i` dead past it
// (the outer loop sets it again) and `j` live past it.
function compacted(o) {
  const rows = o.rows;
  const width = o.width;
  const pool = o.pool;
  const keep = o.keep;
  let kept = 0;
  let r = 0;
  while (r < rows) {
    const base = r * width;
    const nw = o.width;
    let i = 0;
    let j = 0;
    while (i < nw) {
      const item = pool[base + i];
      const doubled = item * 2;
      i = i + 1;
      if (keep[item] === 1) {
        pool[base + j] = doubled;
        j = j + 1;
      }
    }
    kept = kept + j;
    r = r + 1;
  }
  return kept;
}

const pool = [];
for (let k = 0; k < 24; k++) pool.push(k % 5);
const keep = [1, 0, 1, 1, 0, 1, 0, 1, 1, 1];
console.log(compacted({ rows: 4, width: 6, pool, keep }));
console.log(pool.join(","));
// The guard fails: `keep` holds a string, so its header doesn't say Int32,
// and the generic copy runs.
console.log(compacted({ rows: 2, width: 6, pool, keep: [1, 0, 1, 1, 0, "x"] }));

// `last` is set before each read in the loop, but the exit reads it, and a
// loop of no trips leaves it as it was: it is live at the head.
function last_of(o) {
  const n = o.n;
  const data = o.data;
  let last = -1;
  let i = 0;
  while (i < n) {
    last = data[i] + 100;
    i = i + 1;
  }
  return last;
}
const data = [5, 6, 7, 8];
console.log(last_of({ n: 3, data }));
console.log(last_of({ n: 0, data }));

// `seen` is set before each read in the loop, and read past it on both ways
// out, its `break` and its running out.
function found(o) {
  const n = o.n;
  const data = o.data;
  const wanted = o.wanted;
  let seen = 0;
  let at = -1;
  let i = 0;
  while (i < n) {
    seen = data[i];
    if (seen === wanted) {
      at = i;
      break;
    }
    i = i + 1;
  }
  if (at >= 0) return at * 10;
  return seen;
}
console.log(found({ n: 4, data, wanted: 7 }));
console.log(found({ n: 4, data, wanted: 9 }));
console.log(found({ n: 0, data, wanted: 9 }));

// `x` is dead at the head and past the exit, but the store of a fraction
// into the Int32 array `out` leaves the fast copy mid-iteration, and the
// generic copy reads `x` after it: live on that side exit.
function scaled(o) {
  const n = o.n;
  const out = o.out;
  const odd = o.odd;
  let total = 0;
  let i = 0;
  while (i < n) {
    const x = out[i] * 3;
    out[i] = i === odd ? 0.5 : x;
    total = total + x;
    i = i + 1;
  }
  return total;
}
console.log(scaled({ n: 5, out: [1, 2, 3, 4, 5], odd: 2 }));
console.log(scaled({ n: 5, out: [1, 2, 3, 4, 5], odd: 9 }));
