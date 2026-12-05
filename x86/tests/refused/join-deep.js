// stops: RangeError: Maximum call stack size exceeded
// A join nested past the stack's room stops as node's RangeError does,
// after the lines before it, rather than dying of a signal.
console.log("before");
let a = [];
for (let i = 0; i < 10000; i++) a = [a];
console.log(a.join("-").length);
