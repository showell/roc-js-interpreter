// A class with no methods: its instance's one field, set by its
// constructor and read.
class P {
  constructor(x) {
    this.x = x;
  }
}
console.log(new P(1).x);
