// A `for ... of` of a string walks its characters by code point: 😀, past
// U+FFFF, is one character of two UTF-16 units; city's checksum of each
// character's first unit; an empty string is no pass.
let n = 0;
let units = 0;
let out = "";
for (const ch of "aé€😀z") {
  n++;
  units += ch.length;
  out = out + "[" + ch + "]";
}
console.log(n, units, out);
let sum = 0;
for (const ch of "héllo 😀") sum = (sum * 31 + ch.charCodeAt(0)) % 1000003;
console.log(sum);
for (const ch of "") console.log("never", ch);
