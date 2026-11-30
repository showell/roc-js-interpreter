// refused: the function `fewer`, instruction 11: a call with 1 argument to 2 parameters
// A leaf called in a loop, which Inlining would put in line, with fewer
// arguments than its parameters: x86/roc/Inlining.roc declines the site
// (`ParameterCountDiffers`), so the lowering refuses the call as it
// refuses any call of another count (arity.js), never a crash.
function pair(a, b) {
  return b === undefined ? a : a + b;
}

function fewer(k) {
  let t = 0;
  for (let i = 0; i < k; i = i + 1) {
    t = t + pair(i);
  }
  return t;
}

console.log(fewer(5));
