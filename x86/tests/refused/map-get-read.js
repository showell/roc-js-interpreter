// stops: x86: the property `get` of a Map is not compiled yet
const m = new Map([[1, 2]]);
const things = [m, 1];
console.log("before", things[0].size);
console.log(typeof things[0].get);
