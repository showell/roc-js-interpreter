// A name an object inherits from Object.prototype (`toString`,
// `constructor`, `__proto__` and the rest) read where the object has it
// as its own key, or its class has it as a method: the value is the
// object's own, as in node. Where it lacks the name, the read stops by
// name (refused/prototype-name-read.kava), never `undefined`.
const o = { constructor: "made", valueOf: 2, hasOwnProperty: null };
console.log(o.constructor, o.valueOf, o.hasOwnProperty);
console.log(o["constructor"], typeof o.valueOf);
class Shape {
  toString() {
    return "shape";
  }
}
const s = new Shape();
console.log(typeof s.toString, s.toString());
// A key no object has is still `undefined`.
console.log(o.missing, s.missing, typeof o.other);
