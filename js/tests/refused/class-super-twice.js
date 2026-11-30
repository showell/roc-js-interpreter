// refused: unsupported: `super(...)` called twice (line 6, column 5)
class A {}
class B extends A {
  constructor() {
    super();
    super();
  }
}
