// Products a loop's body makes of values the loop never changes: a `for`
// over a grid's rows, a `while` with a literal, a loop that runs no pass
// whose product would pass 2^53, and a product whose operand the loop
// changes.
function grid(rows, width) {
  let sum = 0;
  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < width; c++) sum = sum + r * width + c;
  }
  return sum;
}
function sevens(k, n) {
  let sum = 0;
  let j = 0;
  while (j < n) {
    sum = sum + k * 7 + j;
    j++;
  }
  return sum;
}
function never(a, b, n) {
  let sum = 0;
  for (let i = 0; i < n; i++) sum = sum + a * b + i;
  return sum;
}
function changing(a, n) {
  let sum = 0;
  for (let i = 0; i < n; i++) {
    sum = sum + a * 3 + i;
    a = a + 1;
  }
  return sum;
}
console.log(grid(4, 5), sevens(6, 4), never(9007199254740991, 9007199254740991, 0), changing(2, 3));
