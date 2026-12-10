// refused: arity: `an array's push` takes exactly 1 argument, and is given 2: push one value a call, a loop for many (line 7, column 8)
// An object's own `push` is its own: it exempts no known array's `push`
// from the array's arity.
const box = { push: (x) => x };
console.log(box.push(5));
const xs = [1];
xs.push(1, 2);
console.log(xs);
