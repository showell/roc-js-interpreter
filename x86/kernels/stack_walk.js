// stack_walk.js: a walk with an explicit stack over a graph kept in one flat
// array, `edges`: a node's block is its count of edges, then its edges, each
// an entry of the node it reaches times two plus a flag bit, so the node is
// `entry >> 1`. The arrays are read out of the `st` object's fields, and the
// stack is one array, emptied by pops and pushed onto as the walk goes. A
// walk from a node marks every node it reaches, and fails, taking its marks
// back, at a node with no edges or whose group is not among `groups`, a mask
// tested with `&`. Each round marks a few starting nodes, walks from each
// with `for ... of`, then clears every mark. It has no Roc twin.
const NODES = 4000;
const STARTS = 12;
const ROUNDS = 250000;

function filled(n, x) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(x);
  return out;
}

function truncate(a, n) {
  while (a.length > n) a.pop();
}

function bit(g) {
  return 1 << (g & 31);
}

function walk_from(st, marked, start, groups) {
  const edges = st.edges;
  const group = st.group;
  const first = st.first;
  const seen = st.seen;
  const top = marked.length;
  const stack = st.stack;
  truncate(stack, 0);
  stack.push(start);
  let i = 0;
  let ok = true;
  while (i < stack.length && ok) {
    const e = stack[i];
    i = i + 1;
    const c = first[e >> 1];
    const end = c + 1 + edges[c];
    let k = c + 1;
    while (k < end && ok) {
      const q = edges[k];
      const v = q >> 1;
      if (seen[v] === 0) {
        if (first[v] !== 0 && (bit(group[v]) & groups) !== 0) {
          seen[v] = 1;
          marked.push(v);
          stack.push(q);
        } else {
          ok = false;
        }
      }
      k = k + 1;
    }
  }
  if (!ok) {
    for (let j = top; j < marked.length; j++) seen[marked[j]] = 0;
  }
  return ok;
}

function next_seed(seed) {
  return (seed * 75 + 74) % 65537;
}

// Each node past the first few, one in seven left out, gets one to three
// edges to nodes a little before it; its group rises with it.
function graph(st) {
  const edges = st.edges;
  let seed = 99;
  for (let v = 0; v < NODES; v++) {
    st.group[v] = Math.floor((v * 40) / NODES);
    seed = next_seed(seed);
    if (v >= 8 && seed % 7 !== 0) {
      const count = 1 + (seed >> 3) % 3;
      st.first[v] = edges.length;
      edges.push(count);
      for (let t = 0; t < count; t++) {
        seed = next_seed(seed);
        const back = 1 + (seed % 24);
        const u = v > back ? v - back : 0;
        edges.push(2 * u + 1);
      }
    }
  }
}

function main() {
  const st = {
    edges: [0],
    group: filled(NODES, 0),
    first: filled(NODES, 0),
    seen: filled(NODES, 0),
    stack: [],
  };
  graph(st);
  let seed = 31337;
  let kept = 0;
  let cleared = 0;
  for (let n = 0; n < ROUNDS; n++) {
    const starts = [];
    for (let t = 0; t < STARTS; t++) {
      seed = next_seed(seed);
      const v = 8 + (seed % (NODES - 8));
      if (st.seen[v] === 0 && st.first[v] !== 0) {
        st.seen[v] = 1;
        starts.push(2 * v);
      }
    }
    seed = next_seed(seed);
    const low = seed | next_seed(seed);
    seed = next_seed(next_seed(seed));
    const groups = (seed | next_seed(seed)) * 65536 + low;
    const marked = [];
    for (const e of starts) {
      if (walk_from(st, marked, e, groups)) kept = kept + 1;
    }
    for (const e of starts) st.seen[e >> 1] = 0;
    for (const v of marked) st.seen[v] = 0;
    cleared = cleared + marked.length;
  }
  console.log(kept * 100000 + cleared);
}

main();
