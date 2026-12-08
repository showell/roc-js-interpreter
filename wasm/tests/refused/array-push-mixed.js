// refused: refused: `a` has no type kava proves: type it (`a: number[]`, or the type it holds) (line 4, column 7)
// An array of numbers given a string would hold two kinds of items, which
// no static kind of its items says.
const a = [1, 2];
a.push("three");
console.log(a.length);
