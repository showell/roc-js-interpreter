// `typeof` of a name declared nowhere is "undefined", as in node, where
// any other read of one throws a ReferenceError.
console.log(typeof nothingHere);
console.log(typeof nothingHere === "undefined" ? "absent" : "present");
const t = typeof alsoNothing;
console.log(t, t.length);
function f() { return typeof missingInside; }
console.log(f(), typeof f, typeof Math);
// Of node's own globals, x86 holds `parseInt` and `isNaN` as functions;
// `window` is no global of node's.
console.log(typeof parseInt, typeof isNaN, typeof window);
