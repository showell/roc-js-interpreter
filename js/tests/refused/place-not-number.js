// refused: unsupported: `slice` given a string other than an index, or an object, which node would make a number (line 6)
// A place that is a string, which node makes a number ("bcd"); an infinity
// beside it is the VM's (x86/tests/odd-places.kava).
console.log("abcd".slice(Infinity) + "|");
console.log("abcd".slice("1"), "abcd".slice(null, true));
console.log("abcd".slice(" 1"));
