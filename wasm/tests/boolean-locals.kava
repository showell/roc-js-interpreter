// Booleans held in variables: a flag set in a loop, `!`, `&&` and `||` of
// booleans, `===` and `!==` between them, and printing them.
let done = false;
let n = 0;
while (!done) {
  n++;
  if (n * n > 50) done = true;
}
console.log(done, n);
let seen = false;
for (let i = 0; i < 10; i++) {
  if (i === 7) seen = true;
}
console.log(seen, !seen, !!seen);
const yes = 1 < 2;
const no = 2 < 1;
console.log(yes && no, yes || no, no || no, yes && yes);
console.log(yes === no, yes !== no, yes === true, no === false);
let flip = true;
for (let i = 0; i < 5; i++) {
  flip = !flip;
}
console.log(flip);
let both = yes;
both = both && !no;
console.log(both);
if (seen && done) console.log("both set");
