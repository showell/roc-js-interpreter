// Strings through calls: passed, returned, built by recursion, a string
// and a number side by side as parameters, and a string kept in a variable
// between calls.
function greet(name) {
  return "hello, " + name;
}
function twice(s) {
  return s + s;
}
function repeat(s, n) {
  if (n <= 0) return "";
  return s + repeat(s, n - 1);
}
function shout(s, n) {
  let out = s;
  for (let i = 0; i < n; i++) out += "!";
  return out;
}
function longer(a, b) {
  return a.length >= b.length ? a : b;
}
function countdown(n) {
  if (n === 0) return "go";
  return n + " " + countdown(n - 1);
}
let w = greet("wasm");
console.log(w, w.length);
console.log(twice("ab"), twice(""), twice("é"));
console.log(repeat("xy", 5), repeat("z", 0).length);
console.log(shout(greet("node"), 3));
console.log(longer("short", "longest"), longer("", "a"), longer("ü", "ab"));
let acc = "";
for (let i = 0; i < 4; i++) acc = twice(acc + i);
console.log(acc, acc.length);
console.log(countdown(5), greet(twice("😀")).length);
