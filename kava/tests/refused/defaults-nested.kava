// refused: defaults: this default value is no literal, and a pattern's default is a literal (a number, a string, a boolean, `null` or `undefined`) or nothing: read the item, then test it: `const v = a === undefined ? d : a` (line 5, column 9)
function g() {
  return 1;
}
const [[a = g()] = []] = [];
console.log(a);
