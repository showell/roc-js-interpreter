// A comparator's answer read as node's ToNumber reads it: `true` is 1,
// and `false`, `null`, `undefined` and NaN are 0, the same. Each sort
// here comes to one order whatever the comparisons' order, so it holds
// the answers apart from the order V8 compares in.
const distinct = [5, 3, 9, 1, 7];
console.log(distinct.slice().sort((a, b) => (a > b ? true : -1)));
const repeated = [3, 1, 3, 2, 1];
console.log(repeated.slice().sort((a, b) => (a > b ? 1 : a < b ? -1 : false)));
console.log(repeated.slice().sort((a, b) => (a > b ? 1 : a < b ? -1 : null)));
console.log(repeated.slice().sort((a, b) => (a > b ? 1 : a < b ? -1 : NaN)));
// All the same: a stable sort keeps the order given.
const pairs = [[2, "a"], [1, "b"], [2, "c"]];
console.log(pairs.slice().sort(() => undefined).map((p) => p[1]).join(""));
console.log(pairs.slice().sort(() => false).map((p) => p[1]).join(""));
console.log(pairs.slice().sort(() => null).map((p) => p[1]).join(""));
// Already in order: `a > b` is never true.
console.log([1, 2, 3, 4].sort((a, b) => a > b));
