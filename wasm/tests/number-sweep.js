// A sweep of 4,000 doubles from a fixed generator, each printed, so that
// wasm/roc/NumberText.roc's text of each is held to node's. The generator is
// Park and Miller's minimal standard (16807 * seed mod 2^31 - 1), exact in
// doubles, written out at each draw (the subset has no closures). Each
// double is a ratio of two draws, which gives significands of every length
// up to 17 digits, scaled by a power of ten from 1e-320 to 1e300 made by
// repeated products, so the exponents cover the subnormals, the layout's
// every form and the largest doubles.
const m = 2147483647;
let seed = 20261128;
let count = 0;
while (count < 4000) {
  seed = (seed * 16807) % m;
  const top = seed;
  seed = (seed * 16807) % m;
  let x = top / seed;
  seed = (seed * 16807) % m;
  let steps = (seed % 63) - 32;
  while (steps > 0) {
    x = x * 1e10;
    steps--;
  }
  while (steps < 0) {
    x = x / 1e10;
    steps++;
  }
  seed = (seed * 16807) % m;
  const sign = seed % 2 === 0 ? 1 : -1;
  seed = (seed * 16807) % m;
  console.log(sign * x, x * 1e-7 + (seed % 1000));
  count += 2;
}
