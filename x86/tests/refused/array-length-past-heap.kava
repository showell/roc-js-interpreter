// stops: x86: a throw that nothing catches, which node reports with its source line, is not compiled yet
// A length of 2^45, past 2^32 - 1: Array.from throws node's `RangeError:
// Invalid array length`, uncaught here, as node does, before any block is
// asked for. (It stopped at the heap's count bound, out of memory, until
// that throw; the bound itself is no longer reached from here.)
console.log("before");
const xs = Array.from({ length: 35184372088832 });
console.log(xs.length);
