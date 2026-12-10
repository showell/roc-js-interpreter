// A string keeps its hash in the word past its bytes, worked out on its
// first lookup (x86/roc/Runtime.roc's `text_hash_place`); a literal carries
// it already. Keys of the same bytes built many ways (literals, concatenation,
// slices, numbers made strings, joins, case changes, repeats, pads,
// replacements, split pieces, one-byte strings) must be one key in a Map, a
// Set and an object of many keys (one found by its table), whichever was
// hashed first, and keys of every length from 0 to 40 must find themselves,
// so the word's place past every rounding of the length is held.
const names = [];
for (let i = 0; i < 40; i++) names.push("acct-" + i);

function ways(i) {
  const n = "acct-" + i;
  return [
    n,
    "acct-" + String(i),
    "ac" + "ct-" + i,
    ("xxacct-" + i + "yy").slice(2, 2 + n.length),
    ("acct-" + i + "zz").substring(0, n.length),
    ["acct", String(i)].join("-"),
    ("ACCT-" + i).toLowerCase(),
    ("acct-" + i).toUpperCase().toLowerCase(),
    ("bcct-" + i).replace("b", "a"),
    ("acct-" + i + ",rest").split(",")[0],
    `acct-${i}`,
  ];
}

const m = new Map();
const s = new Set();
const o = {};
// Half the keys go in by their literal-like form, half by a slice, so a hash
// first worked out on either kind is the one the other finds.
for (let i = 0; i < names.length; i++) {
  const k = i % 2 === 0 ? names[i] : ways(i)[3];
  m.set(k, i);
  s.add(k);
  o[k] = i * 10;
}
console.log(m.size, s.size, Object.keys(o).length);

let found = 0;
let missed = 0;
let sum = 0;
for (let round = 0; round < 3; round++) {
  for (let i = 0; i < names.length; i++) {
    for (const k of ways(i)) {
      if (m.get(k) === i && s.has(k) && o[k] === i * 10) found++;
      else missed++;
      sum += m.get(k) + o[k];
    }
  }
}
console.log(found, missed, sum);

// Keys never put in are missing, whatever their hash words hold.
let absent = 0;
for (let i = 40; i < 60; i++) {
  for (const k of ways(i)) {
    if (!m.has(k) && !s.has(k) && o[k] === undefined) absent++;
  }
}
console.log(absent);

// Keys of every length 0 to 40: each its own, found by a copy built anew.
const lengths = new Map();
const byLength = {};
let text = "";
for (let n = 0; n <= 40; n++) {
  lengths.set(text, n);
  byLength[text] = n;
  text += String.fromCharCode(97 + (n % 26));
}
let right = 0;
for (let n = 0; n <= 40; n++) {
  const copy = ("<" + text + ">").slice(1, 1 + n);
  if (lengths.get(copy) === n && byLength[copy] === n) right++;
}
console.log(lengths.size, right, lengths.get(""), byLength[""]);

// One-byte keys, the table's strings, against literals and built ones.
const letters = new Map();
for (const ch of "the quick brown fox") letters.set(ch, (letters.get(ch) ?? 0) + 1);
console.log(letters.get("o"), letters.get("ox".slice(0, 1)), letters.get(String.fromCharCode(32)), letters.size);

// Numbers made strings, as keys.
const counts = {};
for (let i = 0; i < 500; i++) {
  const k = String(i % 37);
  counts[k] = (counts[k] || 0) + 1;
}
let total = 0;
for (let j = 0; j < 37; j++) total += counts["" + j] + counts[String(j)];
console.log(Object.keys(counts).length, total, counts["36"], counts[String(3 * 12)]);

// Repeats and pads of the same bytes.
const pads = new Set();
pads.add("ab".repeat(5));
pads.add("7".padStart(12, "0"));
console.log(pads.has("ababababab"), pads.has("abab" + "abab" + "ab"), pads.has("000000000007"), pads.has(String(7).padStart(12, "0")), pads.size);

// Keys built as the program runs against keys the program writes, whose
// hashes are worked out before it runs (ObjectTable's `key_hash`): each
// must find the other, in an object of many keys.
const fields = {};
for (let i = 0; i < 20; i++) fields["k" + i] = i;
fields.k20 = 20;
fields["k" + "21"] = 21;
console.log(fields.k0, fields.k3, fields.k17, fields.k19, fields.k21);
let back = 0;
for (let i = 0; i <= 21; i++) back += fields[("<k" + i).slice(1, ("<k" + i).length)];
console.log(back, fields["k2" + "0"], fields.k22);
