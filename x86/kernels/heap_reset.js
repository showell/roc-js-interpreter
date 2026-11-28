// heap_reset.js: a binary heap of items ordered by score (sixteenths of
// whole numbers below a thousand, so the compares are of doubles), with each
// item's place in `pos`, every array read out of the `st` object's fields.
// Each round, take removes the top items with a sift down, and a log records
// each taken item and the items after it as entries of item times two plus a
// flag bit. Then reset walks the log backwards: each entry's flag is saved
// with `entry & 1`, its item `entry >> 1` cleared in `state`, and an item
// out of the heap put back with a sift up. It has no Roc twin.
const ITEMS = 2000;
const TAKEN = 2;
const FOLLOWED = 47;
const ROUNDS = 200000;

const absent = -1;

function filled(n, x) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(x);
  return out;
}

// The top item, taken out of the heap.
function take(st) {
  const score = st.score;
  const heap = st.heap;
  const pos = st.pos;
  let len = st.heap_len - 1;
  const top = heap[0];
  pos[top] = absent;
  if (len > 0) {
    const moved = heap[len];
    const ms = score[moved];
    heap[0] = moved;
    pos[moved] = 0;
    let i = 0;
    let down = true;
    while (down) {
      const left = 2 * i + 1;
      if (left >= len) {
        down = false;
      } else {
        let best = left;
        if (left + 1 < len && score[heap[left + 1]] > score[heap[left]]) best = left + 1;
        const bv = heap[best];
        if (score[bv] > ms) {
          heap[i] = bv;
          heap[best] = moved;
          pos[bv] = i;
          pos[moved] = best;
          i = best;
        } else {
          down = false;
        }
      }
    }
  }
  st.heap_len = len;
  return top;
}

// The log's first `end` entries undone, last first.
function reset(st, end) {
  const score = st.score;
  const heap = st.heap;
  const pos = st.pos;
  const flag = st.flag;
  const state = st.state;
  const log = st.log;
  let len = st.heap_len;
  let k = end;
  while (k > 0) {
    k = k - 1;
    const e = log[k];
    const v = e >> 1;
    flag[v] = e & 1;
    state[v] = 0;
    if (pos[v] === absent) {
      heap[len] = v;
      pos[v] = len;
      const s = score[v];
      let i = len;
      len = len + 1;
      while (i > 0) {
        const parent = (i - 1) >> 1;
        const pv = heap[parent];
        if (s > score[pv]) {
          heap[i] = pv;
          heap[parent] = v;
          pos[pv] = i;
          pos[v] = parent;
          i = parent;
        } else {
          i = 0;
        }
      }
    }
  }
  st.heap_len = len;
}

function next_seed(seed) {
  return (seed * 75 + 74) % 65537;
}

function main() {
  const st = {
    score: filled(ITEMS, 0),
    heap: [],
    pos: [],
    heap_len: 0,
    flag: filled(ITEMS, 1),
    state: filled(ITEMS, 0),
    log: filled(ITEMS, 0),
  };
  // Every item out of the heap, then all of them put back by reset.
  let seed = 2026;
  for (let v = 0; v < ITEMS; v++) {
    seed = next_seed(seed);
    st.score[v] = (seed % 1000) / 16;
    st.heap.push(0);
    st.pos.push(absent);
    st.log[v] = 2 * v;
  }
  reset(st, ITEMS);
  let total = 0;
  for (let r = 0; r < ROUNDS; r++) {
    let t = 0;
    for (let d = 0; d < TAKEN; d++) {
      const v = take(st);
      seed = next_seed(seed);
      st.state[v] = 1;
      st.log[t] = 2 * v + (seed & 1);
      t = t + 1;
      for (let f = 0; f < FOLLOWED; f++) {
        seed = next_seed(seed);
        st.log[t] = (2 * v + 2 + seed) % (2 * ITEMS);
        t = t + 1;
      }
    }
    reset(st, t);
    total = (total + st.heap[1] + st.heap[st.heap_len - 1] + st.flag[seed % ITEMS]) % 1000000007;
  }
  console.log(total);
}

main();
