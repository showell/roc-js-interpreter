// refused: defaults: this default value is no literal, and a pattern's default is a literal (a number, a string, a boolean, `null` or `undefined`) or nothing: read the item, then test it: `const v = a === undefined ? d : a` (line 7, column 11)
function g() {
  return 1;
}
try {
  throw [];
} catch ([a = g()]) {
  console.log(a);
}
