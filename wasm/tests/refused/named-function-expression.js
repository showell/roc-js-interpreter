// refused: kava: type: the named function expression `inner` isn't typed by kava yet: declare `function inner(...)` by name and call it (line 2, column 11)
const g = function inner(n: number): number { return n + 1; };
console.log(g(1));
