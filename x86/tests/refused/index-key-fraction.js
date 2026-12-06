// stops: x86: the property `1.5` of a string is not compiled yet
// "1.5" is no index of a string (node reads the property `1.5`, undefined).
const s = "abc";
console.log("before", s["1"]);
console.log(s["1.5"]);
