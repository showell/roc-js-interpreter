// stops: x86: arithmetic on a value that is not a number is not compiled yet
// A call of `Math.floor` in a loop that keeps its facts, of an object whose
// `valueOf` grows the array the loop reads. node runs `valueOf`; the
// compiled program stops before the call, so no code of the program runs
// inside it and the kept facts hold (LoopInvariants' `is_pure_math`).
function f(a) {
  let s = 0;
  for (let i = 0; i < a.length; i++) s = s + Math.floor(a[i]);
  return s;
}

const items = [1, 2];
items.push({
  valueOf() {
    items.push(7);
    return 3;
  },
});
console.log(f(items), items.length);
