// stops: x86: arithmetic on a value that is not a number is not compiled yet
// `g` returns a number or a boolean, so its result's kind is known only as
// it runs: its numbers are made 32-bit integers in line, and `true`, whose
// bits are a NaN's, reaches `runtime_word_of`, which stops the program.
function g(n) {
  if (n > 1) return true;
  return n * 3.5;
}
console.log(g(1) ^ 5, g(0) >> 1, ~g(1));
console.log(g(2) ^ 1);
