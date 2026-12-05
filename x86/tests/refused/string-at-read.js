// stops: x86: the property `at` of a string is not compiled yet
const s = "abc";
console.log("before");
console.log(s.at ? 1 : 0);
