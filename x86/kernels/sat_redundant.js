// sat_redundant.js: the SAT race's lit_redundant (x86/satrace/sat.js, lines
// 480-518), MiniSat's minimisation walk with its explicit stack (`st.stack`)
// over reason clauses in the flat arena [header, meta, lits...], literals as
// 2 * var + sign, `level`, `reason` and `seen` read out of the `st` record's
// fields. The workload is an implication graph over VARS variables: one in
// DECIDED is a decision (no reason), each other's reason clause holds its
// own literal and one to three literals of earlier variables, and its level
// rises with it through LEVELS levels. CONFLICTS times, a learnt clause of
// LEARNT variables is marked seen, as analysis leaves it, and each of its
// literals is tested for redundancy against an abstraction of about three
// levels in four; then the marks are cleared. sat_redundant.roc is its twin.
const VARS = 4000;
const DECIDED = 7;
const LEVELS = 40;
const LEARNT = 12;
const CONFLICTS = 280000;

const none = 0;
const size_mask = 268435455;

function filled(n, x) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(x);
  return out;
}

function truncate(a, n) {
  while (a.length > n) a.pop();
}

function clause_size(header) {
  return header & size_mask;
}

function abstract_level(lv) {
  return 1 << (lv & 31);
}

// sat.js's lit_redundant, line for line.
function lit_redundant(st, min_clear, candidate, abstract_levels) {
  const arena = st.arena;
  const level = st.level;
  const reason = st.reason;
  const seen = st.seen;
  const top = min_clear.length;
  const stack = st.stack;
  truncate(stack, 0);
  stack.push(candidate);
  let i = 0;
  let redundant = true;
  while (i < stack.length && redundant) {
    const p = stack[i];
    i = i + 1;
    const c = reason[p >> 1];
    const end = c + 2 + clause_size(arena[c]);
    let k = c + 3;
    while (k < end && redundant) {
      const q = arena[k];
      const v = q >> 1;
      const lv = level[v];
      if (seen[v] === 0 && lv > 0) {
        const r = reason[v];
        if (r !== none && (abstract_level(lv) & abstract_levels) !== 0) {
          seen[v] = 1;
          min_clear.push(v);
          stack.push(q);
        } else {
          redundant = false;
        }
      }
      k = k + 1;
    }
  }
  if (!redundant) {
    for (let j = top; j < min_clear.length; j++) seen[min_clear[j]] = 0;
  }
  return redundant;
}

function next_seed(seed) {
  return (seed * 75 + 74) % 65537;
}

// The implication graph: a reason clause for each variable past the first
// few that is no decision, its own literal first, then earlier variables'
// negated literals, as a reason clause's are.
function graph(st) {
  const arena = st.arena;
  let seed = 99;
  for (let v = 0; v < VARS; v++) {
    st.level[v] = 1 + Math.floor((v * LEVELS) / VARS);
    seed = next_seed(seed);
    if (v >= 8 && seed % DECIDED !== 0) {
      const size = 2 + (seed >> 3) % 3;
      const cref = arena.length;
      arena.push(size);
      arena.push(0);
      arena.push(2 * v);
      for (let t = 1; t < size; t++) {
        seed = next_seed(seed);
        const back = 1 + (seed % 24);
        const u = v > back ? v - back : 0;
        arena.push(2 * u + 1);
      }
      st.reason[v] = cref;
    }
  }
}

function main() {
  const st = {
    arena: [0],
    level: filled(VARS, 0),
    reason: filled(VARS, none),
    seen: filled(VARS, 0),
    stack: [],
  };
  graph(st);
  let seed = 31337;
  let kept = 0;
  let cleared = 0;
  for (let n = 0; n < CONFLICTS; n++) {
    const learnt = [];
    for (let t = 0; t < LEARNT; t++) {
      seed = next_seed(seed);
      const v = 8 + (seed % (VARS - 8));
      if (st.seen[v] === 0 && st.reason[v] !== none) {
        st.seen[v] = 1;
        learnt.push(2 * v);
      }
    }
    seed = next_seed(seed);
    const low = seed | next_seed(seed);
    seed = next_seed(next_seed(seed));
    const abstract_levels = (seed | next_seed(seed)) * 65536 + low;
    const min_clear = [];
    for (const lit of learnt) {
      if (lit_redundant(st, min_clear, lit, abstract_levels)) kept = kept + 1;
    }
    for (const lit of learnt) st.seen[lit >> 1] = 0;
    for (const v of min_clear) st.seen[v] = 0;
    cleared = cleared + min_clear.length;
  }
  console.log(kept * 100000 + cleared);
}

main();
