// sat_push.js: the SAT race's push_watch (x86/satrace/sat.js, lines
// 197-221), its growth path with it: each literal's watch list a block of
// two-word entries [blocker, cref] in one pool, found by wofs, wlen and wcap,
// moved to the pool's end at twice the room when full, every array read out
// of the `st` record's fields. ROUNDS times, the watches are rebuilt as
// rocsat's rebuild does (a new pool of the zero seed, the tables zeroed;
// sat.js truncates its pool instead, whose pops would be this kernel's
// hottest loop) and PUSHES watches are pushed onto literals picked
// pseudo-randomly among LITS, each push after one watch dropped from another
// list, as propagate's moves leave a list (its `j` behind its `i`). So the
// lists stay short and about one push in ten grows its block, copying about
// 17 words, as in the race. sat_push.roc
// is its twin.
const LITS = 1200;
const PUSHES = 24000;
const ROUNDS = 640;

function filled(n, x) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(x);
  return out;
}

function push_watch(st, lit, blocker, cref) {
  const pool = st.pool;
  const wofs = st.wofs;
  const n = st.wlen[lit];
  const cap = st.wcap[lit];
  if (n === cap) {
    const newcap = Math.max(2 * cap, 4);
    const newofs = pool.length;
    if (n > 0) {
      const oldofs = wofs[lit];
      for (let i = 0; i < 2 * n; i++) pool.push(pool[oldofs + i]);
      for (let i = 0; i < 2 * (newcap - n); i++) pool.push(pool[newofs + i]);
    } else {
      for (let i = 0; i < 2 * newcap; i++) pool.push(pool[i]);
    }
    wofs[lit] = newofs;
    st.wcap[lit] = newcap;
  }
  const j = wofs[lit] + 2 * n;
  pool[j] = blocker;
  pool[j + 1] = cref;
  st.wlen[lit] = n + 1;
}

function next_seed(seed) {
  return (seed * 75 + 74) % 65537;
}

function main() {
  const st = {
    pool: filled(8, 0),
    wofs: filled(LITS, 0),
    wlen: filled(LITS, 0),
    wcap: filled(LITS, 0),
  };
  let seed = 4242;
  let total = 0;
  for (let r = 0; r < ROUNDS; r++) {
    st.pool = filled(8, 0);
    for (let l = 0; l < LITS; l++) {
      st.wofs[l] = 0;
      st.wlen[l] = 0;
      st.wcap[l] = 0;
    }
    for (let k = 0; k < PUSHES; k++) {
      seed = next_seed(seed);
      const gone = (seed >> 6) % LITS;
      if (st.wlen[gone] > 0) st.wlen[gone] = st.wlen[gone] - 1;
      push_watch(st, seed % LITS, (seed >> 4) % LITS, 1 + 5 * k);
    }
    const pool = st.pool;
    total = (total + pool.length + pool[pool.length - 1] + st.wlen[seed % LITS]) % 1000000007;
  }
  console.log(total);
}

main();
