// A string's `indexOf` and `includes` over ASCII and 2-, 3- and 4-byte
// characters, each answer a count of UTF-16 units: a `from` inside 😀's
// pair, at the end and past it; empty text sought; not found.
const t = "aé€😀z€";
console.log(t.indexOf("a"), t.indexOf("é"), t.indexOf("€"), t.indexOf("😀"), t.indexOf("z"), t.indexOf("q"));
console.log(t.indexOf("€", 3), t.indexOf("€", 4), t.indexOf("z", 4), t.indexOf(""), t.indexOf("", 4), t.indexOf("", 99));
console.log(t.includes("😀z"), t.includes("zz"), "".includes(""), "".indexOf("a"), "abc".indexOf("c", 2), "abc".indexOf("c", 3));
console.log("a,b\nc".includes("\n"), "hello. world.".indexOf(".") + 1, t.includes("€", 6), t.includes("€", 7));
