// Functions whose objects' shapes ShapeGuards guards once at the entry (a
// parameter) or after the one write (a `const`), each read in a loop with a
// call, and the ways a read must still answer as node does: a callee that
// adds a key, one that puts an index key in among the entries (which moves
// them), one that only writes keys the object has, a callee known to add
// none, a call through a value nobody knows, a guard that misses at the
// entry, and a parameter written again. The subset has no `delete`, so no
// key is ever taken away.

class State {
  constructor(n) {
    this.count = n;
    this.total = 0;
    this.items = [];
  }
}

// Each callee has a loop, so none is put in line and each call is a call.
function addKey(st, i) {
  for (let k = 0; k < 1; k++) st["extra" + i] = i;
}
function addIndex(st, i) {
  for (let k = 0; k < 1; k++) st[i] = i * 10;
}
function writeOnly(st, i) {
  for (let k = 0; k < 1; k++) {
    st.total = st.total + i;
    st.count = st.count + 1;
  }
}
function pure(a, b) {
  let s = 0;
  for (let k = 0; k < a; k++) s = s + b;
  return s;
}

// The callee adds a key partway: the entries grow and move, and every read
// and write after must reach the new ones.
function withAdd(st, n) {
  let s = 0;
  for (let i = 0; i < n; i++) {
    s = s + st.count + st.total;
    if (i === 2 || i === 5) addKey(st, i);
    st.total = st.total + 1;
  }
  return [s, st.count, st.total, st.extra2, st.extra5];
}
console.log(withAdd(new State(3), 8));
console.log(withAdd({ count: 1, total: 2 }, 7));

// An index key goes in among the entries, moving the others up one.
function withIndex(st, n) {
  let s = 0;
  for (let i = 0; i < n; i++) {
    s = s + st.count * 2 + st.total;
    if (i % 3 === 1) addIndex(st, i);
    st.total = st.total + st.count;
  }
  return [s, st.count, st.total, st[1], st[4], st.items.length];
}
console.log(withIndex(new State(2), 7));

// A callee that writes only keys the object has: no shape changes.
function withWrites(st, n) {
  let s = 0;
  for (let i = 0; i < n; i++) {
    writeOnly(st, i);
    s = s + st.count + st.total;
  }
  return [s, st.count, st.total];
}
console.log(withWrites(new State(1), 9));

// A callee that adds no key anywhere: no test after its call.
function withPure(st, n) {
  let s = 0;
  for (let i = 0; i < n; i++) {
    s = s + pure(2, st.count) + st.total;
    st.total = st.total + 1;
  }
  return [s, st.total];
}
console.log(withPure(new State(4), 6));

// A call through a value: anything may happen, so every shape is tested.
function withUnknown(st, f, n) {
  let s = 0;
  for (let i = 0; i < n; i++) {
    s = s + st.count;
    f(st, i);
    s = s + st.count + st.total;
  }
  return s;
}
console.log(withUnknown(new State(1), writeOnly, 5), withUnknown(new State(1), addKey, 5));
console.log(withUnknown(new State(1), addIndex, 5));

// The guard misses at the entry: keys the other way round, a key missing,
// and an object that gains the missing key in the loop.
function reads(st, n) {
  let s = "";
  for (let i = 0; i < n; i++) {
    s = s + st.count + "," + st.count;
    addKey(st, i);
  }
  return s;
}
console.log(reads({ total: 1, count: 2 }, 3), reads({ total: 1 }, 2), reads(new State(5), 2));
function gains(st, n) {
  let s = "";
  for (let i = 0; i < n; i++) {
    s = s + st.count + "," + st.count;
    if (i === 1) writeOnly(st, i);
    st.count = 7;
  }
  return s;
}
console.log(gains({ total: 0 }, 4));

// A parameter written again: nothing kept for it.
function rebound(st, other, n) {
  let s = 0;
  for (let i = 0; i < n; i++) {
    s = s + st.count;
    writeOnly(st, i);
    if (i === 2) st = other;
  }
  return [s, st.count];
}
console.log(rebound(new State(1), { total: 0, count: 100 }, 5));

// A `const` read in the loop: guarded after its one write.
function local(n) {
  const st = new State(n);
  let s = 0;
  for (let i = 0; i < n; i++) {
    s = s + st.count + st.total * st.count;
    addKey(st, i);
    writeOnly(st, i);
  }
  return [s, st.count, st.total, st.extra3];
}
console.log(local(5));
