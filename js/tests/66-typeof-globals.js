// `typeof` of node's globals the subset holds gives node's answer, and of a
// name neither the program nor node declares, "undefined".
console.log(typeof console, typeof Math, typeof Object, typeof String, typeof Array, typeof Number);
console.log(typeof NaN, typeof Infinity, typeof setTimeout, typeof clearInterval);
console.log(typeof Error, typeof TypeError, typeof Map, typeof Set);
console.log(typeof Json, typeof window, typeof notDeclaredAnywhere);
