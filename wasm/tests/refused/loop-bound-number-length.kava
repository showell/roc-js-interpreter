// refused: kava: type: `i < o.length` compares i64 and number, and an i64 can exceed 2^53, where a number may round it: convert one (`toNumber(i)`) (line 8, column 37)
// A loop's `i64` counter can't be bounded by a `.length` that is a number:
// kava refuses the compare, so every `.length` a `<` of an `i64` counter
// reads is an integer within 2^53, which `bounded_step`
// (wasm/roc/LowerLoops.roc) relies on to drop its step's range trap.
type Sized = { length: number };
const o: Sized = { length: 1e300 };
for (let i: i64 = 9007199254740989; i < o.length; i++) console.log(i);
