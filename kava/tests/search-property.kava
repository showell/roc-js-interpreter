// Only a call of the global `indexOfFrom` is kava's search, written as
// JavaScript's in every build; a property of that name is an object's own,
// called or read, and left as written.
const o = { indexOfFrom: (a, b, c) => 7 };
console.log(o.indexOfFrom("ab", "b", 0));
const kept = o.indexOfFrom;
console.log(kept("ab", "b", 0));
console.log(indexOfFrom("abcabc", "b", 2));
