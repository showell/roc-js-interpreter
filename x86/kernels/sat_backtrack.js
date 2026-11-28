// sat_backtrack.js: the SAT race's backtrack (x86/satrace/sat.js, lines
// 621-655): the loop over the erased trail, saving each variable's phase and
// putting back in the EVSIDS heap each one a pick took out, with its sift
// up; `heap`, `hpos`, `activity`, `phase` and `trail` read out of the `st`
// record's fields, literals as 2 * var + sign. sat.js's pick takes the
// decisions off the heap. ROUNDS times, DECIDED variables are picked and
// each is followed on the trail by FOLLOWED variables it implies (still in
// the heap, as a propagated variable is), and the whole trail is erased.
// The activities are fixed, sixteenths of whole numbers below a thousand.
// sat_backtrack.roc is its twin.
const VARS = 2000;
const DECIDED = 2;
const FOLLOWED = 47;
const ROUNDS = 400000;

const unassigned = 0;
const absent = -1;

function filled(n, x) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(x);
  return out;
}

// sat.js's pick, line for line.
function pick(st) {
  const activity = st.activity;
  const heap = st.heap;
  const hpos = st.hpos;
  const value = st.value;
  const num_vars = st.num_vars;
  let len = st.heap_len;
  let picked = num_vars;
  while (picked === num_vars && len > 0) {
    const root = heap[0];
    len = len - 1;
    hpos[root] = absent;
    if (len > 0) {
      const moved = heap[len];
      heap[0] = moved;
      hpos[moved] = 0;
      let i = 0;
      let down = true;
      while (down) {
        const left = 2 * i + 1;
        if (left >= len) {
          down = false;
        } else {
          const right = left + 1;
          const lv = heap[left];
          let best = left;
          if (right < len) {
            const rv = heap[right];
            const ls = activity[lv];
            const rs = activity[rv];
            if (rs > ls || (rs === ls && rv < lv)) best = right;
          }
          const bv = heap[best];
          const bs = activity[bv];
          const ms = activity[moved];
          if (bs > ms || (bs === ms && bv < moved)) {
            heap[i] = bv;
            heap[best] = moved;
            hpos[bv] = i;
            hpos[moved] = best;
            i = best;
          } else {
            down = false;
          }
        }
      }
    }
    if (value[2 * root] === unassigned) picked = root;
  }
  st.heap_len = len;
  return picked;
}

// sat.js's backtrack, line for line.
function backtrack(st, start, end) {
  const activity = st.activity;
  const heap = st.heap;
  const hpos = st.hpos;
  const phase = st.phase;
  const trail = st.trail;
  let len = st.heap_len;
  for (let k = start; k < end; k++) {
    const lit = trail[k];
    const v = lit >> 1;
    phase[v] = lit & 1;
    if (hpos[v] === absent) {
      heap[len] = v;
      hpos[v] = len;
      const score = activity[v];
      let i = len;
      len = len + 1;
      while (i > 0) {
        const parent = (i - 1) >> 1;
        const pv = heap[parent];
        const pscore = activity[pv];
        if (score > pscore || (score === pscore && v < pv)) {
          heap[i] = pv;
          heap[parent] = v;
          hpos[pv] = i;
          hpos[v] = parent;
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
    num_vars: VARS,
    activity: filled(VARS, 0),
    heap: [],
    hpos: [],
    heap_len: 0,
    phase: filled(VARS, 1),
    value: filled(2 * VARS, unassigned),
    trail: filled(VARS, 0),
  };
  // The heap made from nothing: every variable out of it, then all of them
  // put back by backtrack, so it is ordered as a search's is.
  let seed = 2026;
  for (let v = 0; v < VARS; v++) {
    seed = next_seed(seed);
    st.activity[v] = (seed % 1000) / 16;
    st.heap.push(0);
    st.hpos.push(absent);
    st.trail[v] = 2 * v;
  }
  backtrack(st, 0, VARS);
  let total = 0;
  for (let r = 0; r < ROUNDS; r++) {
    let t = 0;
    for (let d = 0; d < DECIDED; d++) {
      const v = pick(st);
      seed = next_seed(seed);
      st.trail[t] = 2 * v + (seed & 1);
      t = t + 1;
      for (let f = 0; f < FOLLOWED; f++) {
        seed = next_seed(seed);
        st.trail[t] = (2 * v + 2 + seed) % (2 * VARS);
        t = t + 1;
      }
    }
    backtrack(st, 0, t);
    total = (total + st.heap[1] + st.heap[st.heap_len - 1] + st.phase[seed % VARS]) % 1000000007;
  }
  console.log(total);
}

main();
