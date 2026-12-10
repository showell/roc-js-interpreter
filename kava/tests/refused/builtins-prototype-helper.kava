// refused: builtins: this writes into `Array.prototype`, and kava's builtins are fixed: name your own function instead (line 4, column 1)
// A builtin's prototype takes no new property either: a helper is a
// function of your own.
Array.prototype.myHelper = function () {
  return 1;
};
console.log([1].length);
