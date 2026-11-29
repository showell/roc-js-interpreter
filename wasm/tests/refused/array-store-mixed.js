// refused: `names` has no type kava proves: type it (`names: number`, or the type it holds)
const names = ["a", "b"];
names[1] = true;
console.log(names[0]);
