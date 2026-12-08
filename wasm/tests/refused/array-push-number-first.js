// refused: refused: a `push`: a number put in an array that another push or store puts strings in, and an array's items are of one kind (code 0, instruction 5)
// An untyped empty array given a number and then a string: the refusal
// names both kinds and claims no order.
const mixed = [];
mixed.push(1);
mixed.push("x");
console.log(mixed.length);
