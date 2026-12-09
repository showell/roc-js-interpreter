// A `for ... of` over a known array lowered as the counted loop it is
// (x86/roc/CountedWalks.roc): the walk's place an integer counter, its test
// against the length read anew at each step, and the item read as `a[i]`.
// Held to node: a walk of an array pushed to during the walk, one made
// shorter during it, items that are `undefined` (and items written one past
// the end during the walk), a `continue`, nested walks and a walk of a
// string. A walk of a Map, which is live, is never counted, and a program
// with one is lowered with its walks as they were, so none is here.

// Pushed to during the walk: the new items are walked too.
function pushed() {
  const a = [1, 2, 3];
  const seen = [];
  for (const x of a) {
    seen.push(x);
    if (x < 4) a.push(x * 10);
  }
  return [seen, a.length];
}

// Made shorter during the walk: the walk ends at the new length.
function shortened() {
  const a = [1, 2, 3, 4, 5, 6, 7, 8];
  const seen = [];
  for (const x of a) {
    seen.push(x);
    a.pop();
  }
  const b = [5, 6, 7, 8];
  let sum = 0;
  for (const y of b) {
    sum = sum + y;
    b.splice(1, b.length);
  }
  return [seen, a.length, sum];
}

// Items that are `undefined`, and an item written one past the end while
// the walk is under way.
function undefinedItems() {
  const a = [undefined, 1, undefined];
  const kinds = [];
  for (const x of a) {
    kinds.push(typeof x);
    if (a.length < 5) a[a.length] = undefined;
  }
  return [kinds, a.length];
}

// A `continue` finds the place already moved on.
function skipped(xs) {
  let total = 0;
  for (const x of xs) {
    if (x % 2 === 0) continue;
    total = total + x;
  }
  return total;
}

// The same array walked twice, and an array of numbers walked inside an
// indexed loop over it.
function nested(xs) {
  let pairs = 0;
  for (let i = 0; i < xs.length; i++) {
    for (const y of xs) {
      if (xs[i] < y) pairs = pairs + 1;
    }
  }
  return pairs;
}

// A string's characters, walked as the array IterStart makes of them.
function letters(s) {
  const out = [];
  for (const c of s) out.push(c + c);
  return out.join("");
}

console.log(pushed());
console.log(shortened());
console.log(undefinedItems());
console.log(skipped([1, 2, 3, 4, 5, 6, 7]), skipped([]));
console.log(nested([3, 1, 4, 1, 5, 9, 2, 6]));
console.log(letters("walk"));
