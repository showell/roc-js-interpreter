// refused: unsupported: an object whose `toString` and `valueOf` give no primitive, where node throws "TypeError: Cannot convert object to primitive value"
// A template meets an object whose `toString` is no function: node passes
// over it to `valueOf`, which gives the object itself, and throws.
console.log("before");
const o = { toString: 5 };
console.log(`${o}`);
