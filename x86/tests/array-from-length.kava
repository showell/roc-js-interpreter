// Array.from of a length past node's last, 2^32 - 1, throws node's
// RangeError, which a `try` catches (x86/roc/ArrayMethods.roc's
// `most_array_length`); a length of 2^32 - 1 itself is held in
// x86/tests/refused/array-length-most.kava.
for (const length of [4294967296, Infinity, 9007199254740992, 1e300]) {
  try {
    const made = Array.from({ length: length });
    console.log("made", made.length);
  } catch (e) {
    console.log(length, e.name, e.message);
  }
}
// ToLength: a negative, NaN or fractional length.
console.log(Array.from({ length: -Infinity }).length, Array.from({ length: NaN }).length);
console.log(Array.from({ length: 2.7 }).length, Array.from({ length: -1 }).length);
console.log("after");
