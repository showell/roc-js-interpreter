// A string's `charCodeAt` over ASCII and 2-, 3- and 4-byte characters:
// 😀, past U+FFFF, answers its two surrogates, one at each of its units;
// an index at the end or before the start is NaN, as node gives.
const t = "aé€😀z";
console.log(t.charCodeAt(0), t.charCodeAt(1), t.charCodeAt(2), t.charCodeAt(3), t.charCodeAt(4), t.charCodeAt(5));
console.log(t.charCodeAt(6), t.charCodeAt(-1), "".charCodeAt(0), "abc".charCodeAt(2), "abc".charCodeAt(3));
