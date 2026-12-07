// refused: refused: `join` of an array whose items are each a number isn't compiled yet: only an array of strings joins (code 0, instruction 10)
const a: i64[] = [1, 2, 3];
console.log(a.join("-"));
