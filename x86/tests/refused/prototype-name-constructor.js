// stops: x86: the property `constructor` of an object is not compiled yet
// `constructor` read on a class's instance whose class has no such key:
// node reads the class ("function"); it stops by name here.
class C {}
const c = new C();
console.log("before");
console.log(typeof c.constructor);
