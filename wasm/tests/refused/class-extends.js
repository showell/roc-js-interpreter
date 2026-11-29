// refused: a class that extends another
class P {
  constructor(x) {
    this.x = x;
  }
}
class Q extends P {
  constructor(x) {
    super(x);
    this.y = 2;
  }
}
console.log(new Q(1).y);
