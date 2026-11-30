// refused: refused: `points` has no type kava proves: type it (`points: number`, or the type it holds) (line 4, column 7)
// Objects of two shapes in one array: each item's shape would be known only
// as the program runs.
const points = [];
points.push({ x: 1, y: 2 });
points.push({ x: 1, z: 2 });
console.log(points.length);
