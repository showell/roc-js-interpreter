// An array's kind in its header, as js-x86 keeps it: a literal of whole
// numbers, an empty array pushed numbers and one pushed strings (its kind
// falls to values at the first), and an empty array never pushed to.
const whole = [1, 2, 3];
whole.push(0.5);
console.log(whole.length, whole[3]);
const fresh = [];
console.log(fresh.length);
const texts = [];
console.log(texts.length);
texts.push("a");
texts.push("b" + texts[0]);
console.log(texts.length, texts[1]);
const numbers = [];
for (let i = 0; i < 5; i++) numbers.push(i / 2);
console.log(numbers.length, numbers[4]);
