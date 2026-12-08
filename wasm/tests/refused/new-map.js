// refused: refused: `new Map`: a Map isn't compiled yet (line 2, column 32)
const m: Map<string, number> = new Map();
m.set("a", 1);
console.log(m.size);
