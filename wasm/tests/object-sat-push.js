// The SAT race's push_watch (x86/kernels/sat_push.js, at tag parked/sat-race) at a small size,
// its constants written in place and `>>` and Math.max spelled with what
// wasm compiles: the arrays of one state object `st`, read out of its
// fields, grown and written back.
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
    const newcap = 2 * cap > 4 ? 2 * cap : 4;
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
function shifted(x, places) {
  let out = x;
  for (let i = 0; i < places; i++) out = (out - (out % 2)) / 2;
  return out;
}
function main() {
  const lits = 60;
  const st = { pool: filled(8, 0), wofs: filled(lits, 0), wlen: filled(lits, 0), wcap: filled(lits, 0) };
  let seed = 4242;
  let total = 0;
  for (let r = 0; r < 4; r++) {
    st.pool = filled(8, 0);
    for (let l = 0; l < lits; l++) {
      st.wofs[l] = 0;
      st.wlen[l] = 0;
      st.wcap[l] = 0;
    }
    for (let k = 0; k < 1200; k++) {
      seed = next_seed(seed);
      const gone = shifted(seed, 6) % lits;
      if (st.wlen[gone] > 0) st.wlen[gone] = st.wlen[gone] - 1;
      push_watch(st, seed % lits, shifted(seed, 4) % lits, 1 + 5 * k);
    }
    const pool = st.pool;
    total = (total + pool.length + pool[pool.length - 1] + st.wlen[seed % lits]) % 1000000007;
  }
  console.log(total);
}
main();
