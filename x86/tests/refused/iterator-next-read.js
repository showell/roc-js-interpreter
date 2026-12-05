// stops: x86: the property `next` of an iterator is not compiled yet
// A method of a built-in object read as a value stops by name, never
// reads as undefined (node gives the function).
const it = new Map().keys();
console.log("before", it.size);
console.log(typeof it.next);
