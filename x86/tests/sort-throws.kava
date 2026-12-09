// A comparator that throws: the throw reaches the `try`, and the array
// is as it was, as in node.
const a = [3, 1, 2];
try {
  a.sort((x, y) => {
    if (x === 2 || y === 2) throw new Error("met 2");
    return x - y;
  });
  console.log("sorted", a);
} catch (e) {
  console.log("caught", e.message, a);
}
const b = [4, 3];
try {
  b.sort(() => {
    throw new RangeError("no order");
  });
} catch (e) {
  console.log(e.name, e.message, b);
}
console.log("after");
