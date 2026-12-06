// stops: x86: the property `__proto__` of an object is not compiled yet
// `__proto__` read on an object without it as its own key: node reads
// Object.prototype ("object"), which isn't compiled, so it stops by name
// rather than print `undefined`.
console.log("before");
console.log(typeof ({ a: 1 }).__proto__);
