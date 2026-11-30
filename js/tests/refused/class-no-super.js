// refused: unsupported: a derived class's constructor without `super(...)` (line 4, column 3)
class A {}
class B extends A {
  constructor() {
    console.log('no super');
  }
}
new B();
