// refused: refused: `o` has no type kava proves: type it (`o: number`, or the type it holds) (line 2, column 7)
const o = { a: 1 };
const p = { ...o };
console.log(p.a);
