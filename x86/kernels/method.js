// method.js: a class's method called N times on one instance, writing its
// one field and reading it back, as bank_race.js's Random.next does. The
// direct method call (MethodTables) and the field's guarded access
// (FieldSlots) at every call. method.roc is its twin, a record and a
// function.
const N = 20000000;

class Random {
  constructor(seed) {
    this.seed = seed;
  }

  next() {
    this.seed = (this.seed * 48271) % 2147483647;
    return this.seed;
  }
}

function main() {
  const random = new Random(20261126);
  let s = 0;
  for (let i = 0; i < N; i++) s = (s + (random.next() % 500)) % 1000000007;
  console.log(s);
}

main();
