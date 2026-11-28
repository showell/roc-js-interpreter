// Written for SpareKeeping's marks in parked/x86-leafregs (x86/bank/TRIAGE.md,
// "Fix 3"), where Registers stores and loads r9 to r11 and rbx around
// no call of a runtime routine marked as keeping them. `walk` keeps its
// loop's variables in those registers and, each time round, calls `map`,
// `forEach` and `sort` (which use them, and call back into code that keeps
// its own places in them) and `===` and truthiness (which keep them, and so
// are called with no stores). A routine marked wrongly would hand `walk`
// its registers changed, and the totals would come out wrong.
function spin(n) {
  let s = 0;
  let k = 0;
  while (k < n) {
    s = s + k * 3;
    k = k + 1;
  }
  return s;
}

function walk(n) {
  let a = 1;
  let b = 2;
  let c = 3;
  let d = 4;
  let i = 0;
  const items = [5, 3, 9, 1, 7];
  while (i < n) {
    const doubled = items.map((x) => x * 2 + spin(x));
    let seen = 0;
    items.forEach((x) => {
      seen = seen + spin(x) - x;
    });
    const sorted = items.slice().sort((p, q) => q - p + spin(2) - 3);
    if (sorted[0] === doubled.length + 4 && sorted.length) {
      a = a + 1;
    }
    b = b + a + doubled[i % 5];
    c = c * 3 % 1009 + seen;
    d = d + c - b % 7;
    i = i + 1;
  }
  return [a, b, c, d, i];
}

console.log(walk(50));
console.log(walk(7));
