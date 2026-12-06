// refused: unsupported: a `sort` whose function gives a value that is not a number, a boolean, null or undefined (line 3)
// A comparator's string answer, which node makes a number.
console.log([2, 1].sort((a, b) => String(a - b)));
