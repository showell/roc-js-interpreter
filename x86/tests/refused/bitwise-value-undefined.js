// stops: x86: arithmetic on a value that is not a number is not compiled yet
// An array's items have no kind, and `~` of its last, `undefined`,
// reaches `runtime_word_of`, which stops the program; its
// numbers before it are made 32-bit integers in line.
const items = [1.5, -7, 4294967297, undefined];
for (let i = 0; i < items.length; i++) {
  console.log(~items[i], items[i] << 2);
}
