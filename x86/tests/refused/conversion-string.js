// stops: x86: the property `toString` of an object, which node would call here, is not compiled yet
// A class's toString, met by String: node calls it ("P(3)").
class P { constructor(x) { this.x = x; } toString() { return `P(${this.x})`; } }
console.log("before");
console.log(String(new P(3)));
