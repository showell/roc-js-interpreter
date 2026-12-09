// stops: x86: an array of numbers read where it has no item is not compiled yet
// A hot loop's item read whose slow way is a stop, as in sum_array: the
// stores only the stop's way passes are dropped (FrameValues), since a stop
// reads no frame, and the loop still sums before its last trip stops.
function main() {
  const a = [];
  for (let i = 0; i < 10; i++) a.push(i * 3);
  let s = 0;
  for (let i = 0; i < a.length; i++) s = s + a[i];
  console.log(s);
  for (let i = 0; i <= a.length; i++) s = s + a[i];
  console.log(s);
}
main();
