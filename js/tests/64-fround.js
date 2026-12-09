// Math.fround, in line: cvtsd2ss then cvtss2sd. Each value is held to the
// nearest single by an exact comparison, or printed as a whole number, so
// console.log writes it as node does: values that round (to nearest, ties
// to even), NaN, the infinities, -0, a value past a single's largest, the
// subnormals, an integer argument, and a sum carried in
// singles round a loop as Rocco's F32 math is. x86/tests/fround.kava is its
// twin, with a call of no argument too, which js-vm's Math refuses.

// The two rounding ways, and a single's own value kept.
console.log(Math.fround(0.1) === 0.10000000149011612, Math.fround(1.5) === 1.5);
console.log(Math.fround(16777217), Math.fround(16777219), Math.fround(123456789));
console.log(Math.fround(-16777217), Math.fround(0.1) === 0.1);

// NaN, the infinities and -0 are their own answers.
const nan = Math.fround(0 / 0);
console.log(nan !== nan, Math.fround(1 / 0), Math.fround(-1 / 0));
console.log(1 / Math.fround(-0), 1 / Math.fround(0));

// Past a single's largest, 3.4028234663852886e38, is an infinity; the
// largest itself is kept.
console.log(Math.fround(1e39), Math.fround(-1e39));
console.log(Math.fround(3.4028234663852886e38) === 3.4028234663852886e38);

// The subnormals: the least is 2^-149; below half of it is 0, and 2.5 of
// them round to 2.
const least = 1.401298464324817e-45;
console.log(Math.fround(1e-45) === least, Math.fround(1e-46), Math.fround(2.5e-45) / least);
console.log(1 / Math.fround(-1e-46), Math.fround(1.1754942e-38) === 1.1754942106924411e-38);

// An integer argument.
let whole = 0;
for (let i = 0; i < 20; i++) whole = whole + Math.fround(i * 16777215);
console.log(whole);

// A sum carried in singles: each step rounded, as F32 arithmetic is.
let s = 0;
for (let i = 0; i < 1000; i++) s = Math.fround(s + Math.fround(i * 0.1));
console.log(s * 256, Math.fround(Math.sqrt(2)) === 1.4142135381698608);
