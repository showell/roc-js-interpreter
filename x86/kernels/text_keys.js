// text_keys.js: a plain object used as a dictionary of KEYS names
// ("acct-217"), looked up N times by names kept in an array, as
// bank_race.js's `accounts[names[...]]` does. The hashed entry search of
// a string key, its bytes hashed at every lookup. text_keys.roc is its
// twin, a Dict keyed by Str.
const KEYS = 500;
const N = 10000000;

function main() {
  const names = [];
  const values = {};
  for (let k = 0; k < KEYS; k++) {
    const name = "acct-" + k;
    names.push(name);
    values[name] = k * 3;
  }
  let s = 0;
  for (let i = 0; i < N; i++) s = (s + values[names[(i * 7) % KEYS]]) % 1000000007;
  console.log(s);
}

main();
