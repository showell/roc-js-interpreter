// refused: unsupported: `super.fly`, which no parent class has (line 5, column 12)
class A {}
class B extends A {
  m() {
    return super.fly();
  }
}
