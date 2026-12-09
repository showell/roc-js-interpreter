// `a.push(x)` of one argument on a value of no known kind: the in-line fast
// path (BuiltinLowering's `push_fast_items`) within the capacity, and the
// routine at the capacity, where a kind changes, and on a receiver that is
// no array but has a `push` of its own.

function pushed(a, x) {
  return a.push(x);
}

// Within the capacity and at its edge: the lengths answered as they grow.
const grown = [];
const lengths = [];
for (let i = 0; i < 40; i++) lengths.push(pushed(grown, i * 3));
console.log(lengths.join(","));
console.log(grown.length, grown[0], grown[17], grown[39]);

// An integer array taking a fraction, then a string, then an object: each
// kind change kept, and the items read back as they were stored.
const mixed = [1, 2, 3];
console.log(pushed(mixed, 4));
console.log(pushed(mixed, 2.5));
console.log(pushed(mixed, -0));
console.log(pushed(mixed, "five"));
console.log(pushed(mixed, { six: 6 }));
console.log(pushed(mixed, 7));
console.log(mixed.length, mixed[4] * 2, 1 / mixed[5] < 0, mixed[6], mixed[7].six, mixed[8]);
let total = 0;
for (let i = 0; i < 4; i++) total += mixed[i];
console.log(total);

// Doubles past 32 bits, NaN and the infinities into an integer array.
const wide = [0];
pushed(wide, 2147483648);
pushed(wide, NaN);
pushed(wide, -Infinity);
pushed(wide, undefined);
pushed(wide, null);
console.log(wide.length, wide[1] / 2, wide[2] !== wide[2], wide[3] < -1e308, wide[4], wide[5]);

// Strings and arrays into an empty array, its items kept through growth.
const words = [];
for (let i = 0; i < 20; i++) pushed(words, "w" + i);
console.log(words.length, words[0], words[19], words.join("").length);
const nested = [];
for (let i = 0; i < 10; i++) pushed(nested, [i, i + 1]);
console.log(nested.length, nested[9][1], nested[3].length);

// A receiver that is no array, with its own `push`.
class Stack {
  constructor() {
    this.items = [];
  }
  push(x) {
    this.items.push(x * 10);
    return "pushed " + x;
  }
}
const s = new Stack();
console.log(pushed(s, 4));
console.log(pushed(s, 5));
console.log(s.items.join(","));

// Pushes on arrays the compiler knows hold numbers, or whole numbers: the
// same fast path with the receiver's tag known.
const whole = [];
let answered = 0;
for (let i = 0; i < 50; i++) answered += whole.push(i * 2);
console.log(whole.length, answered, whole[49]);
const halves = [1];
for (let i = 0; i < 20; i++) halves.push(i / 2);
console.log(halves.length, halves[20] * 2, halves[3] * 2);

// The answer used in an expression, and a push in a loop through a value.
const values = [grown, words, mixed];
let sum = 0;
for (let i = 0; i < 30; i++) sum += pushed(values[i % 3], i);
console.log(sum, grown.length, words.length, mixed.length);
