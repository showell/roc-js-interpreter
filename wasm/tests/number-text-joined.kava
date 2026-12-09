// A number's text on its way into a string (wasm/roc/Strings.roc's
// `number_joined`): the text is written into the runtime's one scratch
// string and copied out within the same call, so two texts made one after
// the other, a text joined to a string that already holds one, and a text
// made inside a callee called in the middle of a template must each come
// out whole, in node's order.

function label(n) {
  return `#${n}`;
}

function inner(k) {
  return "<" + k + ">";
}

let a = 12;
let b = -0.5;
let c = 1e21;
console.log(`${a}${b}`);
console.log(`${a}-${b}-${c}`);
console.log("x" + a + b);
console.log("y" + (a + b) + c);
const held = "h" + a;
console.log(held + b);
console.log(b + held);
console.log((held + 7) + 8.25);
console.log(`${a}:${label(b)}:${c}`);
console.log(`${inner(a)}${inner(b)}-${a + 1}`);
console.log(label(a) + label(b) + label(c));
let s = "s";
s += a;
s += b;
s += `${c}|${a}`;
console.log(s);
let t = 0;
for (let i = 0; i < 300; i++) {
  const k = `${i}.${i * 0.5}/` + i;
  t = t + k.length;
}
console.log(t);
