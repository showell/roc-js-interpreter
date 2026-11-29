// String orderings `<`, `<=`, `>`, `>=` by UTF-16 code units, as JS
// orders strings: ASCII, prefixes, the empty string, accented letters, CJK,
// and astral characters (emoji, past U+FFFF) against characters from
// U+E000 to U+FFFF, where UTF-16's order (a surrogate, 0xD800, first) is not
// code-point order.
function all(a, b) {
  return `${a < b}${a <= b}${a > b}${a >= b}`;
}
console.log(all("a", "b"), all("b", "a"), all("a", "a"));
console.log(all("", ""), all("", "a"), all("a", ""));
console.log(all("abc", "abd"), all("ab", "abc"), all("abc", "ab"));
console.log(all("Z", "a"), all("10", "9"), all("a", "B"));
console.log(all("é", "e"), all("é", "f"), all("éa", "éb"), all("é", "ê"));
console.log(all("日本", "中国"), all("日", "日本"), all("a日", "a中"));
// U+1F600 (a surrogate pair from 0xD83D) against U+FF21, U+E000, U+FFFD:
// by UTF-16 the emoji is first, by code point last.
console.log(all("😀", "Ａ"), all("Ａ", "😀"), all("😀", ""), all("�", "😀"));
console.log(all("x😀", "x￿"), all("x￿", "x😀"));
// Against characters below U+D800, the emoji is after either way.
console.log(all("😀", "日"), all("日", "😀"), all("😀", "z"));
// Two astral characters, and an astral against the same one longer.
console.log(all("😀", "😁"), all("😁", "😀"), all("𝄞", "😀"), all("😀", "😀a"));
// The least and the most of a few words, through calls.
function least(a, b) {
  return a <= b ? a : b;
}
function most(a, b) {
  return a >= b ? a : b;
}
let low = least(least(least("pear", "Apple"), least("fig", "äpfel")), least("😀", "￿"));
let high = most(most(most("pear", "Apple"), most("fig", "äpfel")), most("😀", "￿"));
console.log(low, high, most("😀", "zebra"));
