// A function, a class and a closure, for the parser's oracle.
function counter(start) {
  let count = start;
  return () => {
    count += 1;
    return count;
  };
}
class Point {
  constructor(x, y) {
    this.x = x;
    this.y = y;
  }
  length() {
    return Math.sqrt(this.x * this.x + this.y * this.y);
  }
}
const next = counter(2.5);
const p = new Point(3, 4);
const [a, ...rest] = [next(), `at ${p.length()}`];
for (const item of rest) {
  if (item?.length > 0) console.log(a, item);
}
