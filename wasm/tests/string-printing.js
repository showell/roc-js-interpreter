// console.log of strings and numbers mixed, the empty string, text that
// isn't ASCII, and a string with spaces and a tab inside.
console.log("a", 1, "b", -0, NaN);
console.log(1, "two", 3);
console.log("");
console.log("", "");
console.log("x", "");
console.log("héllo wörld", "日本", "😀");
console.log("tab\there", "  spaced  ");
let total = 0;
for (let i = 1; i <= 3; i++) {
  total += i;
  console.log("step " + i + ":", total);
}
