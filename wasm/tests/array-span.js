// Spans: `px[row + x]` for x in from..to, read and stored, as a raster's
// span fill walks a row. Inside the buffer the loop is tested once before
// it; a store span that runs past the end pushes, as JavaScript's does; a
// `break` leaves the loop and a `continue` skips a pixel; an empty span
// writes nothing.
function blend(px, row, from, to, add) {
  for (let x = from; x < to; x++) {
    const d = px[row + x];
    if (add === 1) {
      px[row + x] = d + 1;
    } else {
      px[row + x] = d * 2;
    }
  }
  return px[row + from];
}
function fill(px, row, from, to, v) {
  for (let x = from; x < to; x++) px[row + x] = v;
  return px.length;
}
function first_over(px, from, to, limit) {
  let found = -1;
  for (let x = from; x < to; x++) {
    if (px[x] === 0) continue;
    if (px[x] > limit) {
      found = x;
      break;
    }
  }
  return found;
}
const px = [1, 2, 3, 4, 5, 6];
console.log(blend(px, 3, 0, 3, 1), blend(px, 0, 1, 3, 0));
console.log(px[0], px[1], px[2], px[3], px[4], px[5]);
console.log(fill(px, 3, 1, 3, 9), fill(px, 4, 1, 4, 7), fill(px, 0, 2, 2, 8));
console.log(px[0], px[1], px[2], px[3], px[4], px[5], px[6], px[7]);
const zs = [0, 4, 0, 12, 30];
console.log(first_over(zs, 0, 5, 10), first_over(zs, 0, 5, 50), first_over(zs, 4, 5, 10));
