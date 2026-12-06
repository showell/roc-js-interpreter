// refused: unsupported: assigning to `self`, a function expression's own name, which node ignores (line 2)
const r = function self() { const inner = () => { self = 2; }; inner(); return typeof self; };
console.log(r());
