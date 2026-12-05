// refused: unsupported: assigning to `self`, a function expression's own name (line 2, column 29)
const r = function self() { self = 5; return typeof self; };
console.log(r());
