// refused: builtins: this writes over an array's `slice`, and kava's builtins are fixed: name your own function instead (line 5, column 1)
// A known array's builtin method may not be replaced: a call of `slice`
// means what kava's table says.
const xs = [1, 2];
xs.slice = function (a) {
  return a;
};
console.log(xs.slice(1));
