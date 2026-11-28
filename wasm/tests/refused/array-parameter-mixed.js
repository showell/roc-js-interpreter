// refused: a call whose arguments' kinds are not its parameters'
function first(x) {
  return 1;
}
console.log(first(1) + first([2]));
