// stops: x86: `Number` of this text is not compiled yet: only whole numbers of up to 15 digits are
// A place given as text that ToNumber reads as a fraction, which node makes
// 1.5 (a place of 1): x86 reads only a sign and up to 15 digits exactly, so
// it stops by name; places given as such digits, null, a boolean or
// undefined are made numbers (x86/tests/odd-places.js).
console.log("abcd".substring("1"), [1, 2, 3].indexOf(3, "1"), "abc".includes("c", "2"));
console.log([1, 2, 3].indexOf(3, "1.5"));
