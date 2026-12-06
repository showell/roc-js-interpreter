// stops: x86: a throw that nothing catches, which node reports with its source line, is not compiled yet
// A length of 2^62, past 2^32 - 1: Array.from throws node's `RangeError:
// Invalid array length`, uncaught here, as node does, before its items'
// bytes could wrap 64 bits. (It stopped at the count's bound, out of
// memory, until that throw.)
console.log("before");
const xs = Array.from({ length: 4611686018427387904 });
console.log(xs.length);
