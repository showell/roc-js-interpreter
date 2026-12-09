// An array of strings' `join` of a string separator: none, one and many
// items, an empty separator and a long one, items pushed in a loop, items
// and separators past ASCII (each `.length` the UTF-16 units the joined
// string counts), and a joined string joined again.
function digits(n) {
  const parts = [];
  for (let i = 0; i < n; i++) parts.push("" + i);
  return parts;
}

const words = ["one", "two", "three"];
console.log(words.join(", "), words.join("").length, words.join(" -- "));
console.log(["solo"].join("+"), ["", ""].join("|"), ["", "", ""].join("").length);
const empty = digits(0);
console.log("[" + empty.join(",") + "]", empty.join(",").length);
console.log(digits(12).join(""), digits(12).join("").length);
console.log(digits(5).join(" < "));
const odd = ["é", "日本", "😀", "a"];
console.log(odd.join("·"), odd.join("·").length, odd.join("😀").length);
const twice = [words.join("/"), odd.join(""), digits(3).join("")];
console.log(twice.join(" | "), twice.join(" | ").length);
