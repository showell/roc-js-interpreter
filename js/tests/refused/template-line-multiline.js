// refused: unsupported: an object whose `toString` and `valueOf` give no primitive, where node throws "TypeError: Cannot convert object to primitive value" (line 7)
// A substitution's stop names the line of its own `${`, not the template's.
console.log("before");
const o = { toString: 5 };
const s = `a
b ${1}
c ${o}`;
console.log(s);
