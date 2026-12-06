// refused: unsupported: the property `toString` of an object, which node would call here (line 5)
// A sort without a comparator orders by text: node calls each toString.
const b = { toString() { return "b"; } };
const a = { toString() { return "a"; } };
console.log([b, a].sort().length);
