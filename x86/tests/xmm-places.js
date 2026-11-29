// Written for parked/x86-xmm (x86/kernels/README.md, gap 1), where Registers
// kept a function's places of doubles in xmm registers (xmm4 to xmm15) and
// Moves folded a load into the operation that reads it. Each
// function here leans on one edge of that: more places of doubles than
// there are spare xmm registers, doubles live across a call of the
// program's own (which keeps places of its own in the same registers), a
// recursive call, a call of the runtime and a callback the runtime makes,
// NaN and -0 carried round a loop, and integers and doubles mixed in one
// loop. Every value printed is whole, so console.log writes it as node
// does, and every line must be node's.

// Fourteen doubles carried round one loop: more than the twelve spare xmm
// registers, so some stay in the frame.
function many(n) {
  let a = 0.5;
  let b = 1.25;
  let c = 2.5;
  let d = 3.75;
  let e = 0.125;
  let f = 1.5;
  let g = 2.25;
  let h = 0.75;
  let p = 1.125;
  let q = 0.25;
  let r = 3.5;
  let s = 2.75;
  let t = 1.75;
  let u = 0.625;
  for (let i = 0; i < n; i++) {
    a = a + b * 0.5;
    b = b + c - d * 0.25;
    c = c * 0.5 + e;
    d = d - f + 1;
    e = e + g * 0.125;
    f = f * 0.5 + h;
    g = g + p - q;
    h = h * 0.5 + r * 0.25;
    p = p + s * 0.125;
    q = q * 0.5 + t;
    r = r - u + 0.5;
    s = s * 0.5 + a * 0.0;
    t = t + 0.25;
    u = u * 0.5 + 0.125;
  }
  const all = a + b + c + d + e + f + g + h + p + q + r + s + t + u;
  return Math.floor(all * 1024);
}

// A dot product: two item reads a trip, a product and a sum, the loads
// folded into the operations.
function dot(x, y) {
  let total = 0;
  for (let i = 0; i < x.length; i++) total = total + x[i] * y[i];
  return total * 8;
}

// A sum, a difference and a quotient of items, each with a memory operand.
function mixed(x, y) {
  let s = 0;
  let t = 1000;
  let w = 0;
  for (let i = 0; i < x.length; i++) {
    s = s + x[i];
    t = t - y[i];
    w = w + x[i] / 2;
  }
  return s * 1000000 + t * 1000 + w * 4;
}

// A function of the program that keeps doubles of its own in the same
// registers: its callers' doubles must come back from each call as they
// were.
function leaf(v) {
  let acc = v;
  for (let k = 0; k < 3; k++) acc = acc * 0.5 + 1.5;
  return acc;
}

function across(n) {
  let s = 0.25;
  let t = 100.5;
  for (let i = 0; i < n; i++) {
    const got = leaf(i * 0.5);
    s = s + got;
    t = t - got * 0.25;
  }
  return Math.floor((s + t) * 64);
}

// A recursive call between uses of a double.
function down(n, x) {
  if (n === 0) return x;
  const here = x * 0.5 + n;
  const below = down(n - 1, here + 0.25);
  return here + below;
}

// Doubles live across the runtime's calls: a push, a Map's get, a string's
// concatenation and a write to the console.
function runtime(n) {
  const out = [];
  const m = new Map();
  for (let k = 0; k < 10; k++) m.set(k, k * 1.5);
  let s = 0.5;
  let text = "";
  for (let i = 0; i < n; i++) {
    out.push(i * 2.5);
    s = s + m.get(i % 10);
    text = text + "x";
    s = s + out.length * 0.25;
  }
  return Math.floor(s * 4) + text.length;
}

// Doubles live while the runtime calls back into the program, whose
// callback keeps doubles of its own.
function callback(xs) {
  let s = 1.5;
  let t = 2.25;
  const ys = xs.map((v) => {
    let w = v * 0.5;
    for (let k = 0; k < 2; k++) w = w + 0.25;
    return w;
  });
  for (let i = 0; i < ys.length; i++) {
    s = s + ys[i];
    t = t * 0.5 + ys[i];
  }
  return Math.floor((s + t) * 16);
}

// NaN and -0 kept in xmm registers round a loop: a NaN stays NaN, -0 stays
// -0 (1 / -0 is -Infinity), and -0 + 0 is 0.
function special(n) {
  let nan = 0 / 0;
  let negative = -0;
  let product = -1;
  for (let i = 0; i < n; i++) {
    nan = nan + 1;
    negative = negative * 1;
    product = product * 0;
  }
  console.log(nan, negative, 1 / negative, product, 1 / product, negative + 0);
  return nan === nan;
}

// Integers and doubles in one loop: the counter and a remainder stay
// integers, the doubles stay in xmm registers, and each crosses to the
// other.
function both(n) {
  let whole = 0;
  let half = 0.5;
  let sum = 0;
  for (let i = 0; i < n; i++) {
    whole = (whole + i * 7) % 1000;
    half = half + (i % 3) * 0.5;
    sum = sum + whole + half;
  }
  return sum * 2 + whole;
}

console.log(many(0), many(1), many(40));
const xs = [];
const ys = [];
for (let i = 0; i < 50; i++) {
  xs.push((i % 7) * 0.5);
  ys.push((i % 5) * 0.25);
}
console.log(dot(xs, ys), dot([], []), dot([1.5], [2]));
console.log(mixed(xs, ys));
console.log(across(0), across(1), across(25));
console.log(down(0, 1.5) * 4, Math.floor(down(10, 0.5) * 1024));
console.log(runtime(0), runtime(37));
console.log(callback([1, 2, 3, 4.5]), callback([]));
console.log(special(0), special(5));
console.log(both(0), both(100));
