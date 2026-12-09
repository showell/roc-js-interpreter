// Six hundred numbers of every size, from subnormals to near the largest
// double, each written as node writes it (x86/roc/NumberShortest.roc): a
// quotient of a pseudo-random integer, scaled by a power of ten, and its
// neighbours a little above and below.
const scales = [1e-320, 1e-310, 1e-300, 1e-200, 1e-50, 1e-22, 1e-7, 1e-6, 1e-3, 1, 1e3, 1e15, 1e17, 1e20, 1e21, 1e22, 1e50, 1e100, 1e200, 1e300];
let seed = 12345;
for (let round = 0; round < 10; round++) {
  for (let i = 0; i < scales.length; i++) {
    seed = (seed * 48271) % 2147483647;
    const a = (seed / 7919) * scales[i];
    seed = (seed * 48271) % 2147483647;
    const b = (seed % 1000003) / 1024 * scales[i];
    console.log(a, b, -a / 3, a * (1 + 1 / 4503599627370496), b / 10);
  }
}
