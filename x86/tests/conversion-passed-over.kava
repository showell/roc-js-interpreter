// A `valueOf` that is no function is passed over, as node passes it: `+`
// then makes the object's text from Object.prototype's `toString`. The
// near miss, a `toString` that is no function, stops by name
// (refused/conversion-not-function.kava).
const q = { valueOf: 5 };
console.log("" + q, `${q}`, String(q));
const r = { valueOf: null, a: 1 };
console.log(r + "!", [r, q].join("|"));
