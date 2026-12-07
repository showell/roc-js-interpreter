// A string's `slice` at each place beside a surrogate pair, 😀 two
// UTF-16 units: before it, after it, and from each end; the near miss of
// traps/slice-inside-pair.kava, whose cut falls between its units.
const t = "a😀b";
console.log(t.slice(0, 1), t.slice(1, 3), t.slice(3), t.slice(-1), t.slice(-3, -1), t.slice(1, 3).length);
console.log(t.slice(0, 3), t.slice(1), t.slice(4), t.slice(3, 1), t.slice(1, 3) === "😀");
