// Int32 arrays held in an object, read and written in versioned loops whose
// fast copies read their items (written for parked/x86-intarrays, whose
// copies loaded them as integers: x86/SPECIALIZATION.md, "Parked: Int32 items
// stored as integers"), widened mid-loop to a fraction, a string and `undefined`,
// and shared with a function a value holds, which reads them as values.

function sum(st) {
  const a = st.a;
  let t = 0;
  let i = 0;
  while (i < a.length) {
    t = t + a[i];
    i = i + 1;
  }
  return t;
}

// Each item flipped with `^ 1` and stored back, as the SAT race's watch loop
// does, then one stored at `at` as `v`, which may lower the kind mid-loop.
function flip(st, at, v) {
  const a = st.a;
  let i = 0;
  while (i < a.length) {
    if (i === at) a[i] = v;
    else a[i] = a[i] ^ 1;
    i = i + 1;
  }
  return a.length;
}

// The same array read by a function a value holds: generic code.
const reader = (st) => {
  let t = "";
  for (const x of st.a) t = t + x + ";";
  return t;
};

function rounds(v) {
  const st = { a: [0, 1, 2, 3, 4, 5, 6, 7, -2147483648, 2147483647] };
  const out = [];
  out.push(sum(st));
  flip(st, 100, 0);
  out.push(sum(st));
  out.push(reader(st));
  flip(st, 3, v);
  out.push(reader(st));
  out.push(st.a.length);
  st.a.push(5);
  out.push(st.a.indexOf(5));
  out.push(st.a.join(" "));
  return out;
}

console.log(rounds(9));
console.log(rounds(-1));
console.log(rounds("s"));
console.log(rounds(undefined));
console.log(rounds(null));
console.log(rounds(-2147483648));
console.log(rounds(2147483648));
// A fraction stored mid-loop lowers the kind to Numbers; its items are
// doubles from then on.
const fractions = { a: [0, 1, 2, 3, 4, 5] };
flip(fractions, 3, 2.5);
console.log(sum(fractions) * 2, fractions.a[3] * 4, fractions.a[4], fractions.a.indexOf(5));

// A loop that pushes and pops as it reads, the array changing length.
function churn(st) {
  const a = st.a;
  let i = 0;
  let seen = 0;
  while (i < a.length && i < 50) {
    seen = seen + a[i];
    if (a[i] % 2 === 0) a.push(a[i] + 1);
    else if (a.length > 3) a.pop();
    i = i + 1;
  }
  return [seen, a.length, a];
}
console.log(churn({ a: [2, 4, 7, 9, 10] }));
console.log(churn({ a: [] }), churn({ a: [1] }));
