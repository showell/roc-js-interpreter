// refused: arity: `a string's toString` takes no arguments, and is given 1: a string is its own text, so drop the argument; a number's text in a radix, `n.toString(16)`, is read in typed code, where `n`'s type says it is a number (line 5, column 23)
// A program with no types holds a known string's `toString`, which takes
// none (a number's `toString(16)` is not judged there).
const s = "ff";
console.log(s.toString(16));
