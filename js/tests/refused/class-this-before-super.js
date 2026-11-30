// refused: unsupported: `this` before `super(...)` (line 6, column 5)
class A {}
class B extends A {
  constructor() {
    this.x = 1;
    super();
  }
}
