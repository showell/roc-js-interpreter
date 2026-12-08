// refused: refused: `a` has no type kava proves: a pattern takes it apart from each item the loop walks (`item[0]`), and kava proves a pattern's names only for a typed Map's entry, `[key, value]`: walk the items by one name, `for (const item of rows)`, and declare it typed, `const a: number = item[0]` (or the type it holds) (line 4, column 13)
// Its near miss is wasm/tests/pattern-item-read.js, the fix applied.
const rows: number[][] = [[1, 2], [3, 4], [-5, 0.5]];
for (const [a, b] of rows) console.log(a, b);
