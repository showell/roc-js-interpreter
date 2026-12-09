// An item read by a string that is an index, as node's canonical numeric
// string is one: "1" reads item 1 of an array and of a string, and a key
// of ten digits or more reads undefined. Other strings ("01", "-1",
// "1.5") are properties, which stop by name (x86/tests/refused/index-key-*.kava).
const d = [10, 20, 30];
console.log(d["1"], d["0"], d["2"], d["3"], d["4294967295"], d["4294967294"], d["12345678901"]);
const keys = ["0", "1", "2"];
let total = 0;
for (const k of keys) total += d[k];
console.log(total, d["length"]);
const s = "abc";
console.log(s["1"], s["0"], s["3"], s["4294967295"], s["length"]);
