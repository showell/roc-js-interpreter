// Array.from of an object whose `length` is no number reads it as node's
// ToNumber does: `true` is 1, and `false`, `null` and `undefined` 0. A
// string or an object stops by name
// (x86/tests/refused/array-from-length-string.kava).
console.log(Array.from({ length: true }, (_, i) => i));
console.log(Array.from({ length: false }).length, Array.from({ length: null }).length);
console.log(Array.from({ length: undefined }).length, Array.from({}).length);
console.log(Array.from({ length: 2, 0: "a", 1: "b" }));
