// threaded.js: fourteen's decr line alone, a counter that steps down and
// starts again at 3 when it reaches 0, N times. On the way where `op === 2`
// holds and `r === 0` fails, `r - 1` can't be negative, but only a fact that
// ties the two tests together shows it. threaded.roc is its twin.
const N = 50000000;

function main() {
  let r = 3;
  let s = 0;
  for (let i = 0; i < N; i++) {
    const op = i % 3;
    if (op === 2 && r === 0) r = 3;
    else if (op === 2) r = r - 1;
    s = (s + r) & 65535;
  }
  console.log(s);
}

main();
