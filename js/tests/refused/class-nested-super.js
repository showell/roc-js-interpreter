// refused: unsupported: `super(...)` inside a block or an expression (line 4, column 3)
class A {}
class B extends A {
  constructor(flag) {
    if (flag) {
      super();
    }
  }
}
