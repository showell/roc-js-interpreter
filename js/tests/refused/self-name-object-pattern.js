// refused: unsupported: assigning to `self`, a function expression's own name, which node ignores (line 2)
const r = function self() { ({ self } = { self: 1 }); return typeof self; };
console.log(r());
