// refused: unsupported: `this` in a static method (line 4, column 12)
class A {
  static make() {
    return this;
  }
}
