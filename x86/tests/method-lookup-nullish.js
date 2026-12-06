// A builtin method's name (an array's, a Map's or a Set's, a string's)
// called on a value whose kind isn't known before the program runs: an
// `undefined` or `null` receiver throws node's TypeError before any argument
// is evaluated, and a real receiver evaluates its arguments in order.
const seen = [];
const noted = (label, value) => {
  seen.push(label);
  return value;
};
const receivers = (real) => [real, undefined, null];
const tried = (family, call) => {
  for (const v of call.receivers) {
    try {
      console.log(family, call.run(v));
    } catch (e) {
      console.log(family, e.name, e.message);
    }
  }
};

tried("array", {
  receivers: receivers([1, 2]),
  run: (v) => v.push(noted("push a", 3), noted("push b", 4)),
});
tried("array", {
  receivers: receivers([5, 6]),
  run: (v) => v.includes(noted("includes", 6)),
});
tried("collection", {
  receivers: receivers(new Map([["k", 7]])),
  run: (v) => v.get(noted("get", "k")),
});
tried("collection", {
  receivers: receivers(new Set([8])),
  run: (v) => v.has(noted("has", 8)),
});
tried("string", {
  receivers: receivers("abc"),
  run: (v) => v.charCodeAt(noted("charCodeAt", 1)),
});
tried("string", {
  receivers: receivers(" ab "),
  run: (v) => v.padStart(noted("pad a", 6), noted("pad b", "*")),
});
tried("shared", {
  receivers: receivers("abcabc"),
  run: (v) => v.indexOf(noted("indexOf", "c")),
});
console.log(seen.join(" | "));
