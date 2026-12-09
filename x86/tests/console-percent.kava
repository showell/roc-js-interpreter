// A `%` console.log doesn't read as a format directive: alone (node
// formats only when more arguments follow), at the string's end, or before
// a letter node doesn't read. A directive with arguments after it stops by
// name (x86/tests/refused/console-format.kava).
console.log("%s %d 100%");
console.log("100%", 3);
console.log("50% off", "today");
console.log("%x %y %", 1);
console.log(5, "%s", 6);
const p = "%";
console.log(p + "z", p);
