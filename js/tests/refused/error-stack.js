// refused: unsupported: an error's `stack` (line 3)
const e = new Error("x");
console.log(e.stack);
