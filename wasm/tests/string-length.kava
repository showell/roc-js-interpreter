// `.length` counts UTF-16's units: ASCII, accents, a CJK text, an emoji
// (a surrogate pair) and the empty string, alone and added.
console.log("hello".length, "".length);
console.log("café".length, "naïve façade".length);
console.log("日本語".length, "😀".length, ("a😀b" + "é").length);
let s = "";
if (!s) console.log("empty is falsy");
if (s + "x") console.log("x is truthy");
console.log(s.length + 1);
