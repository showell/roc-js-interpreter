// refused: unsupported: printing a circular structure (line 4)
const a = [];
a.push(a);
console.log(a);
