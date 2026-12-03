// stops: x86: `Number` of this text is not compiled yet: only whole numbers of up to 15 digits are
// A fraction is valid number text that js-x86 doesn't read yet
// (x86/roc/NumberReading.roc): it stops rather than guess. The whole
// numbers before it are read.
console.log(Number("12"), Number(" -3 "));
console.log(Number("1.5"));
