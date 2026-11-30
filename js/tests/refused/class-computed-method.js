// refused: unsupported: computed method names (line 4, column 3)
const k = 'm';
class A {
  [k]() {
    return 1;
  }
}
