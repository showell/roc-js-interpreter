// refused: unsupported: `this` outside a class's constructor and methods (line 5, column 14)
class A {
  m() {
    return function () {
      return this;
    };
  }
}
