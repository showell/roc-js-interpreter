// Walks over array literals whose length is known (Unrolling.roc): each is
// unrolled, one copy an item, and must print what node prints.

function sum(xs) {
  let s = 0;
  for (const x of xs) s = s + x;
  return s;
}

// A `continue` goes on to the next copy, a `break` past the last.
function skipping(xs) {
  let s = 0;
  for (const x of xs) {
    if (x === 2) continue;
    if (x === 5) break;
    s = s * 10 + x;
  }
  return s;
}

// Walked twice in one function, and in a loop.
function twice(xs) {
  let s = 0;
  for (let i = 0; i < 3; i++) {
    for (const x of xs) s = s + x * i;
    for (const y of xs) s = s - y;
  }
  return s;
}

function empty() {
  const xs = [];
  let s = 7;
  for (const x of xs) s = s + x;
  return s;
}

// Each item read at its own index, strings and numbers alike.
function words() {
  const ws = ["a", "b", "c"];
  let t = "";
  for (const w of ws) t = t + w + "-";
  return t;
}

// Constant indices into a walked literal, at its length and past it: only
// the copies' own reads take the walk's length as their proof.
function indexed(xs) {
  let s = 0;
  for (const x of xs) s = s + x;
  return [s, xs[2], xs[3], xs[4]];
}

function main() {
  const places = [1024, 256, 64, 16, 4, 1];
  let total = 0;
  for (let bits = 0; bits < 4096; bits++) total = total + sum(places) % (bits + 1);
  console.log(total, sum(places));
  console.log(skipping([1, 2, 3, 4, 5, 6]), skipping([4, 3, 2, 1]));
  console.log(twice([1, 2, 3]));
  console.log(empty(), words());
  console.log(indexed([1, 2, 3]).join(","));
}

main();
