// Arrays of booleans, one byte an item in wasm (wasm/roc/Arrays.roc's
// `item_shift`): pushes past the first room (32) and its doublings, a
// store inside and a store at the length (a push), reads at an index and
// at one past it, `for ... of`, `.length`, an array of them walked and
// pushed to, one in an
// object's field, one passed to a function and returned, and `===` of two.
// Every item is read back next to its neighbours, so a store that wrote 8
// bytes, or a read of 8, shows.
function grown(n) {
  const flags = [];
  for (let i = 0; i < n; i++) flags.push(i % 3 === 0);
  return flags;
}
function text(flags) {
  let s = "";
  for (const f of flags) s = s + (f ? "1" : "0");
  return s;
}
const a = grown(37);
console.log(a.length, text(a));
a[5] = true;
a[6] = false;
a[36] = false;
a[a.length] = true;
console.log(a.length, text(a));
let ones = 0;
for (let i = 0; i < a.length; i++) {
  if (a[i]) ones++;
}
let twos = 0;
for (let i = 0; i + 1 < a.length; i++) {
  if (a[i] && !a[i + 1]) twos++;
}
console.log(ones, twos);
const rows = [grown(5), [true, true], [false]];
for (const row of rows) row.push(true);
let joined = "";
for (const row of rows) joined = joined + text(row) + " ";
console.log(joined, rows.length);
const holder = { name: "flags", flags: [false, true, false] };
holder.flags.push(true);
holder.flags[0] = true;
console.log(holder.name, text(holder.flags), holder.flags.length);
// Loops whose one push a pass is reserved before them (wasm/roc/LowerLoops.roc,
// `presized_loops`): onto an array already holding items, from a counter
// that starts past 0, of no passes, of numbers and of strings; and a loop
// that breaks, which isn't presized and grows as before.
const more = [true];
for (let i = 3; i < 3 + 9; i++) more.push(i % 2 === 0);
for (let i = 5; i < 2; i++) more.push(true);
const halves = [0.5];
for (let i = 0; i < more.length; i++) halves.push((i) / 2);
const words = [];
for (let i = 0; i < 6; i++) words.push("w" + i);
const cut = [];
for (let i = 0; i < 100; i++) {
  if (i === 70) break;
  cut.push(true);
}
let sum = 0;
for (const h of halves) sum = sum + h;
let said = "";
for (const w of words) said = said + w;
console.log(text(more), more.length, halves.length, sum, said, cut.length);
// Two arrays pushed in turn, in loops that break so neither is presized:
// each grows out of its record's 32 items at its 33rd and from one block to
// the next at its 65th, the old block freed while the other grows.
function turns(n) {
  const left = [];
  const right = [];
  for (let i = 0; i < 1000; i++) {
    if (i === n) break;
    left.push(i % 2 === 0);
    right.push(i % 5 === 0);
  }
  return text(left) + " " + text(right);
}
console.log(turns(32));
console.log(turns(33));
console.log(turns(65));
const same = a;
console.log(same === a, grown(3) === grown(3), text(grown(0)).length);
