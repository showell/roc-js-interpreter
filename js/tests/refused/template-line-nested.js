// refused: unsupported: an object whose `toString` and `valueOf` give no primitive, where node throws "TypeError: Cannot convert object to primitive value" (line 8)
// The stop of a substitution in a template nested in another's names the
// inner `${`'s line.
console.log("before");
const o = { toString: 5 };
const s = `a ${
  `x
  ${o}`
}`;
console.log(s);
