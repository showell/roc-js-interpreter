// refused: `o` has no type kava proves: type it (`o: number`, or the type it holds)
const o = { a: 1 };
o.a = "one";
console.log(o.a);
