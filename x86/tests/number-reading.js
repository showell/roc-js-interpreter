// Number, parseInt and isNaN with their scoped meaning
// (x86/roc/NumberReading.roc): every case here is one js-x86 compiles
// exactly (a sign and up to 15 digits, a radix's digits up to 2^53) or text
// that is no number at all, which is NaN. The valid forms it doesn't
// compile stop the program (tests/refused/number-*.js, parse-int-*.js).
const texts = [
  "0", "-0", "+7", "  42  ", "\t\n12\r", "", "   ", "\v\f9",
  "123456789012345", "-123456789012345", "007",
  "abc", "12abc", "1 2", "+", "-", "--1", "+-1", "0x", "0xg", "0b2",
  "0o9", "1e", "1e+", ".", "e5", "Inf", "infinity", "-0x10", "1_000",
  "1.2.3", "..1", "0x10 x", "Infinityx", "+ 1",
];
for (const t of texts) {
  console.log("[" + t + "]", Number(t), isNaN(t));
}
console.log(Number(), Number(true), Number(false), Number(null), Number(undefined));
console.log(Number(5), Number(-2.5), Number(NaN), Number("17") + 1);
console.log(isNaN(1.5), isNaN(NaN), isNaN(0 / 0), isNaN(undefined), isNaN(null), isNaN(true));
console.log(isNaN("12"), isNaN(""), isNaN("x"), isNaN(7));

const ints = [
  "12", "  -42abc", "0x1F", "0X1f", "-0x10", "z", "", "  ", "-0", "+5",
  "12.9", "1e3", "9007199254740992", "0x", "0xg", " \n 8 ", "--3",
];
for (const t of ints) {
  console.log("[" + t + "]", parseInt(t));
}
console.log(parseInt("ff", 16), parseInt("0xff", 16), parseInt("0xff", 10), parseInt("z", 36));
console.log(parseInt("Z", 36), parseInt("101", 2), parseInt("12", 1), parseInt("12", 37));
console.log(parseInt("12", 0), parseInt("7", 8), parseInt("8", 8), parseInt("12", undefined));
console.log(parseInt("12", NaN), parseInt("12", 2.9), parseInt("0x10", 0), parseInt("-ZZ", 36));
console.log(parseInt("12", -1), parseInt("12", Infinity), parseInt("1z", 35), parseInt("12", 4294967306));
let radix = 10;
for (let i = 0; i < 3; i++) {
  console.log(parseInt("101", radix), Number("" + i), isNaN(parseInt("q", radix)));
  radix = radix - 4;
}
console.log(String(1.5), String(true), String("s"), String(null), String(-0), String(12));
