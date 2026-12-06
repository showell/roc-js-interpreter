// refused: unsupported: `map` over an array its function shortened, which leaves holes in node (line 6)
// node's map answers an array of the length it began with, so the places
// the function took away are holes: [ 2, 4, 6, <1 empty item> ].
const f = [1, 2, 3, 4];
console.log("before");
console.log(f.map((x) => { f.pop(); return x * 2; }));
