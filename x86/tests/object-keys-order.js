// An object's keys in JavaScript's order: its index keys first, ascending,
// then its other keys as they were added, whatever order the index keys
// came in. Object.keys, values, entries, for...of over them and printing all
// read it.
function show(label, o) {
  const ks = Object.keys(o);
  console.log(label, ks, ks.length, Object.values(o), Object.entries(o).length);
  const seen = [];
  for (const [k, v] of Object.entries(o)) seen.push(k + "=" + v);
  console.log(label, seen.join(","), o);
}

show("named", { a: 1, b: 2, c: 3 });

const indexed = {};
indexed[3] = "three";
indexed[0] = "zero";
indexed["1"] = "one";
show("index", indexed);

const mixed = { name: "m", kind: "k" };
mixed[2] = "two";
mixed["0"] = "zero";
mixed.size = 5;
show("mixed", mixed);

const late = {};
late[7] = "seven";
late.x = 1;
late.y = 2;
late[1] = "one";
late.z = 3;
late[4] = "four";
show("late", late);

// Past the count from which an object's keys are hashed, so the table is
// rebuilt after each index key goes in among the entries.
const big = {};
for (let i = 0; i < 12; i++) big["k" + i] = i;
big[5] = "five";
big[2] = "two";
big.last = true;
big[9] = "nine";
show("big", big);
console.log(big.k0, big.k11, big[2], big[5], big[9], big.last, big["5"]);
big[5] = "FIVE";
big.k3 = 33;
console.log(Object.keys(big).length, big[5], big.k3);

// A key written again stays where it was.
const again = { a: 1 };
again[1] = "one";
again.a = 2;
again[1] = "uno";
again[0] = "zero";
show("again", again);

// An instance's index keys go after its hidden keys (its mark and its
// classes'), so it stays an instance: its methods, instanceof and its fields
// read as before. An error's the same way.
class P {
  constructor() {
    this.a = 1;
    this.b = 2;
    this.c = 3;
  }
  sum() {
    return this.a + this.b + this.c + this[0];
  }
}
class Q extends P {
  constructor() {
    super();
    this.d = 4;
  }
}
const q = new Q();
q[3] = "x";
q[0] = 10;
q.e = 5;
console.log(q.sum(), q instanceof P, q instanceof Q, q[0], q[3], q.a, q.d, q.e);
const e = new Error("boom");
e[1] = 1;
e[0] = 0;
console.log(e.message, e.name, e[0], e[1]);
try {
  throw e;
} catch (x) {
  console.log(x.message, x[1]);
}
