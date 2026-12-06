// stops: x86: the property `valueOf` of an object, which node would call here, is not compiled yet
// An object's valueOf, met by `+` with a string: node calls it ("n=5").
const o = { valueOf() { return 5; } };
console.log("before");
console.log("n=" + o);
