// refused: `o` has no type kava proves: type it (`o: number`, or the type it holds)
const o = { a: 1 };
const p = { ...o };
console.log(p.a);
