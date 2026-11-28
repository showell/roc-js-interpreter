// refused: a class or `new`
class P {
  constructor(x) {
    this.x = x;
  }
}
console.log(new P(1).x);
