// Arrays of booleans, one byte an item in wasm (wasm/roc/Arrays.roc's
// `booleans_mark`): pushes past the first room (4) and its doublings, a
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
const same = a;
console.log(same === a, grown(3) === grown(3), text(grown(0)).length);
