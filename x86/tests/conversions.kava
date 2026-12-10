// An object made text by join, String, a template or `+`: node calls its
// toString, or for `+` its valueOf first. An object with neither is
// [object Object]; one with its own toString or valueOf, or its class's,
// is refused by name (x86/tests/refused/conversion-*.kava).
const plain = { a: 1 };
console.log([plain, 2].join("-"), String(plain), `${plain}`, "x" + plain, plain + "y");
let s = "s:";
s += plain;
console.log(s);
// valueOf alone: String, a template and join call toString, not valueOf.
const valued = { valueOf() { return 5; } };
console.log(String(valued), `${valued}`, [valued].join(","));
// A class without either method.
class Point { constructor(x) { this.x = x; } norm() { return this.x; } }
const p = new Point(3);
console.log(String(p), `<${p}>`, [p, p].join("|"), "p=" + p);
class Point3 extends Point { constructor(x) { super(x); this.z = 0; } }
console.log(`${new Point3(1)}`);
// An error is its name and its message.
console.log(String(new Error("boom")), `${new TypeError("bad")}`);
