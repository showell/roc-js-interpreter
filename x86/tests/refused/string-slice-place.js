// stops: x86: `slice` from a place that is not a number is not compiled yet
// A place that is a string, which node would make a number; an infinity
// beside it is compiled (x86/tests/odd-places.js).
console.log("abcd".slice(Infinity) + "|");
console.log("abcd".slice("1"));
