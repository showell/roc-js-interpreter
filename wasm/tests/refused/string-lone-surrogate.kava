// refused: kava: unsupported: a \u escape of half a surrogate pair (line 5, column 19)
// A lone surrogate can't be held in UTF-8, so no wasm string has one: the
// front end refuses the escape. Its near miss is string-char-codes, whose 😀
// is the pair written as itself.
const s: string = "\uD83D";
console.log(s.length, s.charCodeAt(0));
