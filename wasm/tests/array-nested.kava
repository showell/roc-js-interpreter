// Arrays of arrays: a grid built row by row, a literal of rows, read and
// written two deep, walked by nested `for ... of`, and an array of objects
// that hold arrays of objects.
function grid(rows, cols) {
  const g = [];
  for (let r = 0; r < rows; r++) {
    const row = [];
    for (let c = 0; c < cols; c++) row.push(r * cols + c);
    g.push(row);
  }
  return g;
}

const g = grid(4, 5);
g[2][3] = -1;
let s = 0;
for (const row of g) {
  for (const x of row) s = s + x;
}
console.log(g.length, g[3].length, g[2][3], g[3][4], s);
const rows = [[1, 2], [3], []];
rows[2].push(4);
rows.push([5, 6, 7]);
console.log(rows.length, rows[2][0], rows[3][2]);
const names = [["a", "b"], ["c"]];
names[1].push("d");
console.log(names[1][1] + names[0][0]);
const trees = [];
for (let i = 0; i < 3; i++) {
  const kids = [];
  for (let k = 0; k <= i; k++) kids.push({ id: i * 10 + k });
  trees.push({ id: i, kids: kids });
}
let ids = 0;
for (const t of trees) {
  for (const k of t.kids) ids = ids + k.id + t.id;
}
console.log(trees.length, trees[2].kids.length, trees[2].kids[2].id, ids);
