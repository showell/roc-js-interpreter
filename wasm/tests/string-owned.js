// Ownership's frees of strings (wasm/roc/LowerOwned.roc's rules O1 and O2, the
// strings' facts Kinds.roc's `owned_strings`): a string a `+`, a `+=` or a
// template makes is freed at its code's return, or in a loop once the site
// has made its next, when no live slot and no stack place still holds it.
// Each function pairs a string that escapes or stays held (kept) with a
// near miss beside it that is freed; a wrong free would let the next
// string land on one still read, and a line would differ from node's. Each
// loop pushes into an array made before it, so no pass hands its heap back.

// Each item's text joined, so a string overwritten in place shows.
function joined(a) {
  let out = "";
  for (const s of a) out = out + s + ",";
  return out;
}

// Returned: escapes; the scratch beside it is freed at the return.
function returned(k) {
  const scratch = "s" + k;
  const kept = "r" + k + scratch.length;
  return kept;
}

// Stored into an older object and an older array, and pushed.
function stored(box, into, n) {
  const sums = [];
  for (let i = 0; i < n; i++) {
    const freed = "f" + i;
    box.label = "b" + i;
    into.push("p" + i);
    sums.push(freed.length);
  }
  let t = 0;
  for (const x of sums) t = t + x;
  return t;
}

// A callee that keeps its argument (returns it) and one that only reads it.
function same(s) {
  return s;
}
function width(s) {
  return s.length;
}
function passed(n) {
  const all = [];
  let w = 0;
  for (let i = 0; i < n; i++) {
    const read = "w" + i;
    w = w + width(read);
    const kept = same("k" + i);
    all.push(kept);
  }
  return joined(all) + w;
}

// Aliases: `t = s; s += "x"` with `t` read after, and a plain churn beside.
function aliased(n) {
  const all = [];
  let s = "a";
  for (let i = 0; i < n; i++) {
    const t = s;
    s += "x";
    const churn = "c" + i;
    all.push(t + churn.length);
  }
  return joined(all) + s;
}

// Carried by its variable: `s += "x"` reads `s`, the first string or the
// site's last, a merge only (Escapes.roc), so each earlier string is freed
// once the next is made. A copy of `s` is returned, never `s`.
function carried(n) {
  let s = "c";
  for (let i = 0; i < n; i++) {
    s += i % 5 === 0 ? "y" : "x";
    const churn = "q" + i;
    s += churn.length > 2 ? "" : "-";
  }
  return s + ".";
}

// The near misses: `s` returned after its loop, pushed every third pass,
// and handed to a callee that keeps it (`same`) every other pass.
function carriedOut(n) {
  let s = "r";
  for (let i = 0; i < n; i++) {
    s += i % 4 === 0 ? "y" : "x";
    const churn = "q" + i;
    s += churn.length > 2 ? "" : "-";
  }
  return s;
}
function carriedPushed(n) {
  const all = [];
  let s = "p";
  for (let i = 0; i < n; i++) {
    s += "x";
    if (i % 3 === 0) all.push(s);
    const churn = "q" + i;
    all.push(churn);
  }
  return joined(all) + s;
}
function carriedHanded(n) {
  const all = [];
  let s = "h";
  for (let i = 0; i < n; i++) {
    s += "x";
    if (i % 2 === 0) all.push(same(s));
    const churn = "q" + i;
    all.push(churn);
  }
  return joined(all);
}

// Constants assigned then concatenated: the constant is never freed.
function constants(n) {
  const all = [];
  for (let i = 0; i < n; i++) {
    let s = "const";
    s = s + i;
    const t = "const" + "";
    all.push(t);
    all.push(s.length > 5 ? "long" : "short");
  }
  return joined(all);
}

// A number's text inside templates, a callee's text in the middle.
function templates(n) {
  const sums = [];
  let last = "";
  for (let i = 0; i < n; i++) {
    const t = `${i}:${returned(i)}:${i * 0.25}`;
    sums.push(t.length);
    last = t;
  }
  let w = 0;
  for (const x of sums) w = w + x;
  return last + "/" + w;
}

// Kept across a `break`: the last string made is read past the loop.
function broken(n) {
  const sums = [];
  let last = "none";
  for (let i = 0; i < 1000; i++) {
    last = "b" + i + "-" + i * 3;
    sums.push(last.length);
    if (i >= n) break;
  }
  return last + sums.length;
}

const box = { label: "", n: 0 };
const into = [];
let total = 0;
for (let i = 0; i < 30; i++) {
  total = total + stored(box, into, i) + returned(i).length;
}
console.log(total, box.label, joined(into).length);
console.log(returned(7), passed(6));
console.log(aliased(5));
console.log(constants(4));
console.log(templates(12));
console.log(broken(9), broken(2000));
console.log(carried(40), carriedOut(30));
console.log(carriedPushed(12), carriedHanded(10));
