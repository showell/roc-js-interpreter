// stops: x86: `charAt` of a place that is not a number is not compiled yet
// A place that is a string, which node makes a number ("b"); a fraction
// beside it is compiled (x86/tests/odd-places.js).
console.log("abc".charAt(1.5));
console.log("abc".charAt("1"));
