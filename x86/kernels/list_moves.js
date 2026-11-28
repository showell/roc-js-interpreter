// list_moves.js: lists of pairs kept in one pool, each list a block of the
// pool found by its start, length and room, every array read out of the
// `st` object's fields. append adds a pair to a list, moving the list to the
// pool's end at twice the room when it is full. Each round, the pairs whose
// first item is marked stay where they are and every other pair is moved to
// another list, chosen by bitwise operators on the pair's second item, which
// has no kind (an item of the pool). So scan's inner loop is a loop inside a
// loop, guarded on its arrays and left by side exits, with a call in it that
// isn't inlined (append has loops of its own). It has no Roc twin.
const LISTS = 512;
const PAIRS = 4096;
const MARKS = 1024;
const ROUNDS = 3000;

function filled(n, x) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(x);
  return out;
}

function append(st, k, a, b) {
  const pool = st.pool;
  const start = st.start;
  const n = st.len[k];
  const room = st.room[k];
  if (n === room) {
    const bigger = Math.max(2 * room, 4);
    const moved_to = pool.length;
    if (n > 0) {
      const from = start[k];
      for (let i = 0; i < 2 * n; i++) pool.push(pool[from + i]);
      for (let i = 0; i < 2 * (bigger - n); i++) pool.push(pool[moved_to + i]);
    } else {
      for (let i = 0; i < 2 * bigger; i++) pool.push(pool[i]);
    }
    start[k] = moved_to;
    st.room[k] = bigger;
  }
  const j = start[k] + 2 * n;
  pool[j] = a;
  pool[j + 1] = b;
  st.len[k] = n + 1;
}

// Each list in turn: a pair whose first item is marked is kept, packed down
// to the list's front; any other is moved to another list, never k itself,
// chosen by its second item and by whether one of the next two pairs is
// marked (a short search with no call in it). Gives how many pairs moved.
function scan(st) {
  const mark = st.mark;
  let moved = 0;
  let k = 0;
  while (k < LISTS) {
    const base = st.start[k];
    const n = st.len[k];
    let pool = st.pool;
    let i = 0;
    let j = 0;
    while (i < n) {
      const a = pool[base + 2 * i];
      const b = pool[base + 2 * i + 1];
      i = i + 1;
      if (mark[a] === 1) {
        pool[base + 2 * j] = a;
        pool[base + 2 * j + 1] = b;
        j = j + 1;
      } else {
        let t = i;
        const stop = n < i + 3 ? n : i + 3;
        while (t < stop && mark[pool[base + 2 * t]] !== 1) t = t + 1;
        append(st, k ^ (1 + ((b >> 1) & 31) + 32 * (t & 1)), a, b ^ 1);
        pool = st.pool;
        moved = moved + 1;
      }
    }
    st.len[k] = j;
    k = k + 1;
  }
  return moved;
}

function next_seed(seed) {
  return (seed * 75 + 74) % 65537;
}

function main() {
  const st = {
    pool: filled(8, 0),
    start: filled(LISTS, 0),
    len: filled(LISTS, 0),
    room: filled(LISTS, 0),
    mark: filled(MARKS, 0),
  };
  let seed = 4242;
  for (let p = 0; p < PAIRS; p++) {
    seed = next_seed(seed);
    append(st, seed % LISTS, (seed >> 3) % MARKS, p);
  }
  let total = 0;
  for (let r = 0; r < ROUNDS; r++) {
    for (let m = 0; m < MARKS; m++) {
      seed = next_seed(seed);
      st.mark[m] = (seed >> 2) & 1;
    }
    total = (total + scan(st)) % 1000000007;
  }
  console.log(total * 1000 + st.pool.length % 1000);
}

main();
