// refused: unsupported: printing or listing a class instance (line 7)
class P {
  constructor() {
    this.x = 1;
  }
}
console.log(Object.keys(new P()));
