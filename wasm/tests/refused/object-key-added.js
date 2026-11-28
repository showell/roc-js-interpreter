// refused: the key `b` added to an object after its literal
const o = { a: 1 };
o.b = 2;
console.log(o.a);
