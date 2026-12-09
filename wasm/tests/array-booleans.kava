// Arrays of booleans: a sieve of flags written in place, a literal, pushed
// to, read in tests and walked, printed one by one.
function sieve(n) {
  const prime = [];
  for (let i = 0; i < n; i++) prime.push(i > 1);
  for (let i = 2; i * i < n; i++) {
    if (prime[i]) {
      for (let j = i * i; j < n; j = j + i) prime[j] = false;
    }
  }
  return prime;
}

const prime = sieve(60);
let count = 0;
let list = "";
for (let i = 0; i < prime.length; i++) {
  if (prime[i]) {
    count++;
    list = list + i + " ";
  }
}
console.log(count, list);
const flags = [true, false, true];
flags.push(!flags[1]);
flags[0] = flags[0] && flags[1];
for (const f of flags) console.log(f);
console.log(flags[3] === true, flags.length);
