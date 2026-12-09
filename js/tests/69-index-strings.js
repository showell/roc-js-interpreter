// An item read by a string that is an index, as node's canonical numeric
// string is one: "1" reads item 1 of an array and of a string. (A key of
// ten digits, which x86/tests/index-strings.kava holds too, the VM refuses
// by name: `4294967295` is a property.)
const d = [10, 20, 30];
console.log(d["1"], d["0"], d["2"], d["3"], d["4294967294"]);
const keys = ["0", "1", "2"];
let total = 0;
for (const k of keys) total += d[k];
console.log(total, d["length"]);
const s = "abc";
console.log(s["1"], s["0"], s["3"], s["length"]);
