// refused: unsupported: `__proto__:` in an object literal, which sets the object's prototype (line 4, column 13)
// `__proto__:` sets the object's prototype in node: `o.a` is 1, and
// Object.keys(o) is ["b"]. The parser refuses it, so js-x86 does too.
const o = { __proto__: { a: 1 }, b: 2 };
console.log(o.a, o.b, Object.keys(o));
