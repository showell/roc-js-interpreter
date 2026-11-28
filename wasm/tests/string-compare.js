// `===` and `!==` of strings: the same text made two ways, texts of one
// length that differ, a prefix, and a string beside a number.
let a = "abc";
let b = "ab" + "c";
console.log(a === b ? 1 : 0, a !== b ? 1 : 0);
console.log("abd" === a ? 1 : 0, "ab" === a ? 1 : 0, "" === "" ? 1 : 0);
console.log("1" === 1 ? 1 : 0, 1 !== "1" ? 1 : 0);
let hits = 0;
let word = "";
for (let i = 0; i < 6; i++) {
  word += "z";
  if (word === "zzzz") hits = hits + 10;
  if (word !== "zz") hits++;
}
console.log(hits);
switch (b) {
  case "ab":
    console.log("no");
    break;
  case "abc":
    console.log("yes");
    break;
}
