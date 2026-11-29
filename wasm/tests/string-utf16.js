// Strings of 2-, 3- and 4-byte UTF-8 (a 4-byte character is a surrogate
// pair, two UTF-16 units) through every string operation wasm compiles,
// with `.length` of each result: the units word a string's maker keeps.
const two = "é";
const three = "日";
const four = "😀";
console.log(two, two.length, three, three.length, four, four.length);
console.log("ñandú", "ñandú".length, "Ελλάδα", "Ελλάδα".length);
console.log("𝄞𝄢", "𝄞𝄢".length, "a𐍈b", "a𐍈b".length);

// `+` of two strings, and of a string and a number either way round.
const mixed = two + three + four;
console.log(mixed, mixed.length, (four + four).length, (mixed + mixed).length);
console.log(four + 1.5, (four + 1.5).length, (-0.25 + three).length);
console.log(("" + four).length, (four + "").length, ("" + "").length);

// `+=` in a loop: each round adds a pair, a 3-byte and a 2-byte character.
function grown(rounds) {
  let s = "";
  for (let i = 0; i < rounds; i++) {
    s += four;
    s += three + two;
  }
  return s;
}
console.log(grown(1), grown(1).length, grown(10).length, grown(100).length);

// Template literals of strings, numbers and booleans around the characters.
const n = 42;
const flag = true;
const t = `${four}=${n}${two}${flag}${three}`;
console.log(t, t.length);
console.log(`${t}${t}`.length, `${four}`.length, `é${four}日`.length);

// Comparisons and `switch` on texts holding the characters.
console.log(mixed === two + three + four, mixed !== mixed + "", four < "�");
console.log(four + "a" > four, two <= two + four, three >= two);
function kind(s) {
  switch (s) {
    case "é": return "two";
    case "日": return "three";
    case "😀": return "four";
    default: return "other";
  }
}
console.log(kind(two), kind(three), kind(four), kind(four + two), kind(four + two).length);

// Strings through calls and recursion keep their counts.
function wrapped(s, depth) {
  if (depth === 0) return s;
  return wrapped("[" + s + four + "]", depth - 1);
}
const w = wrapped(three, 5);
console.log(w, w.length);

// The tests: a string of only a pair is truthy, the empty string falsy.
if (four) console.log("a pair is truthy", four.length);
if (!(four + "").length) console.log("never");
console.log(("ab" + four + "cd").length + (two + three).length);
