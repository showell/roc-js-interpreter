// A string method called on a receiver whose kind isn't known before the
// program runs, with 0, 1, 2 and more arguments, each argument's effects in
// order: a string's own routine, an object's or an instance's own property
// of that name, and the TypeError of an `undefined` or `null` receiver. (A
// number, a boolean or an object without the method stops by name in x86,
// not tested here.)
const seen = [];
const noted = (label, value) => {
  seen.push(label);
  return value;
};
const pick = (i) => ["abc", { charCodeAt: (a, b, c) => `own ${a} ${b} ${c}` }, undefined, null][i];

for (let i = 0; i < 4; i++) {
  const v = pick(i);
  if (typeof v === "string") {
    console.log(v.charCodeAt(), v.charCodeAt(noted("one", 1)), v.charCodeAt(noted("a", 2), noted("b", 0)));
    console.log(v.charCodeAt(noted("x", 0), noted("y", 1), noted("z", 2)), v.charCodeAt(v.charCodeAt(0) - 97));
    console.log(v.padStart(noted("w", 6), noted("f", "-")), v.substring(noted("s", 1), v.length), v.replace("b", "B", noted("extra", 9)));
  } else if (i === 1) {
    console.log(v.charCodeAt(), v.charCodeAt(noted("one", 1)), v.charCodeAt(noted("a", 2), noted("b", 3)));
    console.log(v.charCodeAt(noted("x", 4), noted("y", 5), noted("z", 6)), v.charCodeAt(v.charCodeAt(7)));
  } else {
    try {
      console.log(v.charCodeAt(noted("before the throw", 0)));
    } catch (e) {
      console.log(e.name, e.message);
    }
  }
}
console.log(seen.join(" "));

class Words {
  constructor(text) {
    this.text = text;
  }
  replace(sought, by, more) {
    return `${this.text}: ${sought} by ${by} ${more}`;
  }
  startsWith(prefix) {
    return `${this.text} from ${prefix}`;
  }
  trim() {
    return `trim of ${this.text}`;
  }
}
const both = [new Words("w"), "a b c"];
for (const w of both) console.log(w.startsWith(noted("from", "a")), w.replace(" ", "_"), w.replace(" ", "_", 3), w.trim());

// A string reached as a value in a loop, as the text race reads its bytes.
const lines = ["line one", "two", 7];
let sum = 0;
for (const line of lines) {
  if (typeof line !== "string") continue;
  for (let i = 0; i < line.length; i++) sum += line.charCodeAt(i);
}
console.log(sum);
