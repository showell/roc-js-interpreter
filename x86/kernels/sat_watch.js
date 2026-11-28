// sat_watch.js: the SAT race's propagate (x86/satrace/sat.js, lines 261-346),
// its watch loop above all: the blocker test, the clause visit with its swap
// and its search for a new watch, and the watch moved by push_watch. The data
// is sat.js's: the flat clause arena [header, meta, lits...], literals as
// 2 * var + sign, the watch lists in one pool with wofs, wlen and wcap, the
// trail, and every array read out of the `st` record's fields. The workload
// is a random 3-SAT formula over VARS variables with RATIO clauses a
// variable, so a watch list holds about RATIO watches, as sat.js's do on the
// race's instances. DECISIONS times, the next unassigned variable is decided
// (its saved phase, flipped one time in eight) and propagated; a conflict
// undoes the last BACKJUMP levels and a full assignment undoes them all, so
// the trail stays deep and most watches meet an assigned clause, as a CDCL
// search's do. No clause is learnt. sat_watch.roc is its twin.
const VARS = 300;
const RATIO = 5;
const DECISIONS = 280000;
const BACKJUMP = 2;
const FLIP = 8;

const unassigned = 0;
const true_val = 1;
const false_val = 2;
const none = 0;
const size_mask = 268435455;

function filled(n, x) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(x);
  return out;
}

function clause_size(header) {
  return header & size_mask;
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

function assign(st, lit, from, dl) {
  const v = lit >> 1;
  st.value[lit] = true_val;
  st.value[lit ^ 1] = false_val;
  st.level[v] = dl;
  st.reason[v] = from;
  st.trail[st.trail_len] = lit;
  st.trail_len = st.trail_len + 1;
}

// sat.js's cancel_until, with sat.js's backtrack's phase saving folded in.
function cancel_until(st, lvl) {
  const value = st.value;
  const trail = st.trail;
  const phase = st.phase;
  const start = st.dl > lvl ? st.trail_lim[lvl] : st.trail_len;
  let i = st.trail_len;
  while (i > start) {
    i = i - 1;
    const lit = trail[i];
    value[lit] = unassigned;
    value[lit ^ 1] = unassigned;
    phase[lit >> 1] = lit & 1;
  }
  st.trail_len = start;
  st.dl = Math.min(st.dl, lvl);
  st.qhead = start;
}

// sat.js's propagate, line for line.
function propagate(st, dl) {
  const arena = st.arena;
  const value = st.value;
  const level = st.level;
  const reason = st.reason;
  const trail = st.trail;
  let trail_len = st.trail_len;
  let qhead = st.qhead;
  let props = st.propagations;
  let confl = none;
  while (qhead < trail_len) {
    const p = trail[qhead];
    qhead = qhead + 1;
    props = props + 1;
    const false_lit = p ^ 1;
    const base = st.wofs[p];
    const nw = st.wlen[p];
    let pool = st.pool;
    let i = 0;
    let j = 0;
    while (i < nw) {
      const blocker = pool[base + 2 * i];
      const c = pool[base + 2 * i + 1];
      i = i + 1;
      if (value[blocker] === true_val) {
        pool[base + 2 * j] = blocker;
        pool[base + 2 * j + 1] = c;
        j = j + 1;
      } else {
        const l0 = arena[c + 2];
        const l1 = arena[c + 3];
        let first = l0;
        if (l0 === false_lit) {
          arena[c + 2] = l1;
          arena[c + 3] = false_lit;
          first = l1;
        }
        if (first !== blocker && value[first] === true_val) {
          pool[base + 2 * j] = first;
          pool[base + 2 * j + 1] = c;
          j = j + 1;
        } else {
          const end = c + 2 + clause_size(arena[c]);
          let k = c + 4;
          while (k < end && value[arena[k]] === false_val) k = k + 1;
          if (k < end) {
            const lk = arena[k];
            arena[c + 3] = lk;
            arena[k] = false_lit;
            push_watch(st, lk ^ 1, first, c);
            pool = st.pool;
          } else {
            pool[base + 2 * j] = first;
            pool[base + 2 * j + 1] = c;
            j = j + 1;
            if (value[first] === false_val) {
              confl = c;
              qhead = trail_len;
              while (i < nw) {
                pool[base + 2 * j] = pool[base + 2 * i];
                pool[base + 2 * j + 1] = pool[base + 2 * i + 1];
                i = i + 1;
                j = j + 1;
              }
            } else {
              value[first] = true_val;
              value[first ^ 1] = false_val;
              level[first >> 1] = dl;
              reason[first >> 1] = c;
              trail[trail_len] = first;
              trail_len = trail_len + 1;
            }
          }
        }
      }
    }
    st.wlen[p] = j;
  }
  st.trail_len = trail_len;
  st.qhead = qhead;
  st.propagations = props;
  return confl;
}

function next_seed(seed) {
  return (seed * 75 + 74) % 65537;
}

// The planted assignment's sign of variable v: every clause holds a literal
// it makes true, so the formula is satisfiable.
function planted(v) {
  return ((v * 37) >> 2) & 1;
}

// A random 3-SAT formula: three distinct variables a clause, each signed by
// the seed (the third by the planted assignment when the first two miss
// it), stored and watched as sat.js's learn does.
function formula(st, clauses) {
  const arena = st.arena;
  let seed = 12345;
  for (let c = 0; c < clauses; c++) {
    seed = next_seed(seed);
    const a = seed % VARS;
    seed = next_seed(seed);
    const b = (a + 1 + (seed % (VARS - 1))) % VARS;
    seed = next_seed(seed);
    let d = seed % VARS;
    while (d === a || d === b) d = (d + 1) % VARS;
    const sa = (seed >> 3) & 1;
    const sb = (seed >> 5) & 1;
    let sd = (seed >> 7) & 1;
    if (sa !== planted(a) && sb !== planted(b)) sd = planted(d);
    const cref = arena.length;
    arena.push(3);
    arena.push(0);
    arena.push(2 * a + sa);
    arena.push(2 * b + sb);
    arena.push(2 * d + sd);
    push_watch(st, arena[cref + 2] ^ 1, arena[cref + 3], cref);
    push_watch(st, arena[cref + 3] ^ 1, arena[cref + 2], cref);
  }
}

function main() {
  const st = {
    arena: [0],
    pool: filled(8, 0),
    wofs: filled(2 * VARS, 0),
    wlen: filled(2 * VARS, 0),
    wcap: filled(2 * VARS, 0),
    value: filled(2 * VARS, unassigned),
    level: filled(VARS, 0),
    reason: filled(VARS, none),
    trail: filled(VARS, 0),
    trail_lim: filled(VARS, 0),
    phase: filled(VARS, 1),
    dl: 0,
    trail_len: 0,
    qhead: 0,
    propagations: 0,
  };
  for (let v = 0; v < VARS; v++) st.phase[v] = planted(v);
  formula(st, RATIO * VARS);
  let seed = 777;
  let v = 0;
  let conflicts = 0;
  let assigned = 0;
  for (let r = 0; r < DECISIONS; r++) {
    if (st.trail_len === VARS) cancel_until(st, 0);
    while (st.value[2 * v] !== unassigned) v = (v + 1) % VARS;
    seed = next_seed(seed);
    let sign = st.phase[v];
    if (seed % FLIP === 0) sign = sign ^ 1;
    st.trail_lim[st.dl] = st.trail_len;
    st.dl = st.dl + 1;
    assign(st, 2 * v + sign, none, st.dl);
    const confl = propagate(st, st.dl);
    if (confl !== none) {
      conflicts = conflicts + 1;
      cancel_until(st, st.dl > BACKJUMP ? st.dl - BACKJUMP : 0);
    }
    assigned = assigned + st.trail_len;
  }
  console.log(st.propagations + conflicts * 1000 + assigned * 7 + st.pool.length);
}

main();
