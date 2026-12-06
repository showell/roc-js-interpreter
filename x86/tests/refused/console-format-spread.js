// stops: x86: console.log format directives (`%`) are not compiled yet
// A spread's first item may be the format string too: node prints "x3y".
const xs = ["x%sy", 3];
console.log("before", ...[1, 2]);
console.log(...xs);
