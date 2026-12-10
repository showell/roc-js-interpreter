// stops: x86: `reduce` of an empty array with no first value, which throws in node, is not compiled yet
// Kava holds a `reduce` of an array it knows to its initial value
// (kava/tests/refused/arity-reduce-one.kava); one of a parameter, whose
// kind no rule proves, isn't judged, and reaches x86's own stop.
function total(xs) {
  return xs.reduce((a, b) => a + b);
}
console.log(total([1]));
console.log(total([]));
