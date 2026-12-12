// Object.keys, Object.values and Object.entries of an array: its indices
// as keys are whole numbers' texts ("0", "1"), as node writes them. The VM
// wrote them as Roc's Dec text ("0.0", "1.0") until object_listing's
// counter was typed U64. node prints:
//   [ '0', '1', '2' ]
//   [ 'a', 'b', 'c' ]
//   [ [ '0', 'a' ], [ '1', 'b' ], [ '2', 'c' ] ]
//   0,1,2 0-a|1-b|2-c
//   []
const items = ["a", "b", "c"];
console.log(Object.keys(items));
console.log(Object.values(items));
console.log(Object.entries(items));
const joined = Object.entries(items).map((pair) => pair[0] + "-" + pair[1]).join("|");
console.log(Object.keys(items).join(","), joined);
console.log(Object.keys([]));
