// refused: unsupported: `slice` given a value that is not a number, which node makes one (line 5)
// A place that is a string, which node makes a number ("bcd"); an infinity
// beside it is the VM's (x86/tests/odd-places.js).
console.log("abcd".slice(Infinity) + "|");
console.log("abcd".slice("1"));
