// `super.m` in a chain of classes: each class's `super` is its own
// parent's method, whichever class the instance is, so a method named at
// two levels and called through `super` at both runs each once (it ran
// the middle one forever, a stack overflow, until the table's key for a
// parent's method named the parent).
class A { m() { return "A.m"; } n() { return "A.n:" + this.m(); } }
class B extends A { m() { return "B.m>" + super.m(); } }
class C extends B { n() { return "C.n>" + super.n(); } }
class D extends C { m() { return "D.m>" + super.m(); } n() { return "D.n>" + super.n(); } }
console.log(new D().n());
console.log(new C().n(), new B().n(), new A().n());
const all = [new A(), new B(), new C(), new D()];
console.log(all.map((x) => x.m()).join(" | "));
console.log(all.map((x) => (x instanceof B) + "/" + (x instanceof C)).join(" "));

// A parent that inherits the method it is asked for through `super`.
class E extends A {}
class F extends E { m() { return "F>" + super.m(); } }
console.log(new F().m(), new F().n());

// Two classes of one parent, each calling the parent's method.
class G extends A { m() { return "G>" + super.m(); } }
class H extends A { m() { return "H>" + super.m(); } }
console.log(new G().m(), new H().m(), new G().n());

// Constructors through the chain, with a default constructor between.
class Animal {
  constructor(name) { this.name = name; }
  speak() { return this.name + " makes a sound"; }
}
class Dog extends Animal {
  constructor(name) { super(name); this.kind = "dog"; }
  speak() { return super.speak() + " (woof)"; }
}
class Puppy extends Dog {
  speak() { return "small " + super.speak(); }
}
const p = new Puppy("rex");
console.log(p.speak(), p.kind, p instanceof Puppy, p instanceof Dog, p instanceof Animal);
console.log(new Dog("fido").speak(), new Animal("cat").speak());
