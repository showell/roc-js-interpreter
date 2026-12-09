// Math's pure functions in loops that keep their facts (LoopInvariants'
// `is_pure_math`): a call of the global `Math` runs no code of the program.
// A parameter and a local named `Math`, whose `floor` grows the array the
// loop reads, are other objects, and their loops keep nothing, so each read
// finds the array as it now is, as in node.
function walked(places, program) {
  let s = 0;
  for (const place of places) s = s * 4 + (Math.floor(program / place) % 4) + Math.max(place, 2) - Math.abs(-1);
  return s;
}

function counted(a) {
  let s = 0;
  for (let i = 0; i < a.length; i++) s = s + Math.sqrt(a[i]) + Math.min(a[i], 3) + Math.trunc(a[i] / 3);
  return s;
}

function shadowedParameter(Math, a) {
  let s = 0;
  for (let i = 0; i < a.length; i++) s = s + Math.floor(a[i]);
  return s;
}

function shadowedLocal(a) {
  const Math = {
    floor(x) {
      if (a.length < 8) a.push(x + 1);
      return x;
    },
  };
  const b = a;
  let s = 0;
  for (let i = 0; i < b.length; i++) s = s + Math.floor(b[i]);
  return s;
}

function main() {
  console.log(walked([1024, 256, 64, 16, 4, 1], 2730), counted([1, 4, 9, 16]));
  const grown = [1, 2, 3];
  const grower = {
    floor(x) {
      if (grown.length < 6) grown.push(x * 2);
      return x;
    },
  };
  console.log(shadowedParameter(grower, grown), grown);
  const local = [5, 6];
  console.log(shadowedLocal(local), local);
}

main();
