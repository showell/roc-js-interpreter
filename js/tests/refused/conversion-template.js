// refused: unsupported: the property `toString` of an object, which node would call here (line 6)
// A toString the class extends, met by a template: node calls it ("<S!>").
class S { toString() { return "S!"; } }
class T extends S {}
console.log("before");
console.log(`<${new T()}>`);
