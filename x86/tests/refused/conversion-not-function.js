// stops: x86: an object whose `toString` is not a function (node tries `valueOf`, then throws "TypeError: Cannot convert object to primitive value") is not compiled yet
// A template meets an object whose `toString` is no function: node passes
// over it to `valueOf`, which gives the object itself, and throws.
console.log("before");
const o = { toString: 5 };
console.log(`${o}`);
