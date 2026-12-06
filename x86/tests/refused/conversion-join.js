// stops: x86: the property `toString` of an object, which node would call here, is not compiled yet
// An object with its own toString, joined: node calls it ("1-O!").
console.log("before");
const o = { toString() { return "O!"; } };
console.log([1, o].join("-"));
