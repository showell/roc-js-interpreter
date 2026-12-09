// Growth that hands its old block back (wasm/roc/Arrays.roc and Objects.roc,
// Strings.roc's free lists): an array or an object whose items or entries
// moved to a bigger block frees the old one, and later blocks reuse it. Had a
// free been wrong, a later block would land on items still read, and a sum
// below would differ from node's.

// The sum of an array's items, each weighted by its place.
function weighed(a) {
  let t = 0;
  for (let i = 0; i < a.length; i++) t = t + a[i] * (i + 1);
  return t;
}

// Two arrays grown in turn, so each one's freed blocks are the other's to
// reuse, and a third made after both.
function interleaved(n) {
  const a = [];
  const b = [];
  for (let i = 0; i < n; i++) {
    a.push(i);
    b.push(n - i);
  }
  const c = [];
  for (let i = 0; i < n; i++) c.push(i * 3);
  return weighed(a) + weighed(b) * 7 + weighed(c) * 11;
}

// An array named by two variables, grown through each.
function aliased(n) {
  const a = [];
  const b = a;
  for (let i = 0; i < n; i++) a.push(i);
  for (let i = 0; i < n; i++) b.push(i * 2);
  const pad = [];
  for (let i = 0; i < n; i++) pad.push(-1);
  return weighed(a) + weighed(b) + a.length + b.length + pad.length;
}

// An array held inside an object and inside another array, grown after it
// was put there, then read through each holder.
function held(n) {
  const xs = [];
  const box = { items: xs, count: 0 };
  const shelf = [xs];
  for (let i = 0; i < n; i++) {
    box.items.push(i);
    box.count = box.count + 1;
  }
  const pad = [];
  for (let i = 0; i < n; i++) pad.push(i + 1000);
  let t = weighed(box.items) + box.count + weighed(pad);
  for (const s of shelf) t = t + weighed(s);
  return t;
}

// An array a function grows for its caller, as its argument.
function grow(a, n) {
  for (let i = 0; i < n; i++) a.push(i * i);
  return a.length;
}
function passed(n) {
  const a = [1];
  const made = grow(a, n);
  const b = [];
  grow(b, n);
  return weighed(a) + weighed(b) + made;
}

// Booleans, a byte an item, and strings grown past many doublings.
function flags(n) {
  const on = [];
  for (let i = 0; i < n; i++) on.push(i % 3 === 0);
  const words = [];
  for (let i = 0; i < n; i++) words.push("w" + i);
  let t = 0;
  for (const f of on) if (f) t = t + 1;
  for (const w of words) t = t + w.length;
  return t;
}

// Arrays of 5 items: each grows once, out of the room inside its record,
// which is never freed; later arrays must not land on it.
function small(n) {
  const all = [];
  for (let i = 0; i < n; i++) {
    const a = [i, i, i, i];
    a.push(i + 1);
    all.push(a);
  }
  let t = 0;
  for (const a of all) t = t + weighed(a);
  return t;
}

// Objects of 10 keys, made in a function: the entries grow past the 4 in
// the record, then past 8, which frees the 8's block.
function wide(i) {
  return { k0: i, k1: i + 1, k2: i + 2, k3: i + 3, k4: i + 4, k5: i + 5, k6: i + 6, k7: i + 7, k8: i + 8, k9: i + 9 };
}
function objects(n) {
  const all = [];
  for (let i = 0; i < n; i++) all.push(wide(i));
  let t = 0;
  for (const o of all) t = t + o.k0 + o.k3 * 2 + o.k8 * 3 + o.k9 * 4;
  return t;
}

// A loop whose passes hand their heap back (wasm/roc/PassReset.roc), each
// pass growing an array that frees its blocks: the free lists drop them at
// each jump back, and blocks freed before the loop stay below its mark.
function passes(n) {
  const before = [];
  for (let i = 0; i < 300; i++) before.push(i);
  let t = 0;
  for (let i = 0; i < n; i++) {
    const a = [];
    for (let j = 0; j < 40 + (i % 7); j++) a.push(j + i);
    const b = [];
    for (let j = 0; j < 20; j++) b.push(j);
    t = t + weighed(a) + b[19];
  }
  const after = [];
  for (let i = 0; i < 300; i++) after.push(i * 2);
  return t + weighed(before) + weighed(after);
}

console.log(interleaved(1000));
console.log(aliased(700));
console.log(held(500));
console.log(passed(300));
console.log(flags(2000));
console.log(small(200));
console.log(objects(100));
console.log(passes(500));
