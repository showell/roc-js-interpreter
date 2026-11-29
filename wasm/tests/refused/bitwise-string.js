// refused: `|` of a string
// A bitwise operator is compiled of numbers alone: a string's ToInt32 would
// read it as a number as the program runs.
const s = "12";
console.log(s | 1);
