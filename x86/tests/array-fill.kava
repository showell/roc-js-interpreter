// An array's `fill(v)` over the whole array: every item made the one
// value, the array itself the answer, over each kind of item an array holds
// here (whole numbers, which its header keeps as Int32 until a store says
// otherwise, numbers with fractions, -0, strings, booleans, objects, a mix),
// an empty array, an alias that sees the change, and a value known an array
// only as it runs.
const whole = [1, 2, 3];
whole.fill(7);
console.log(whole, whole.length);
const fractions = [1.5, 2.5];
console.log(fractions.fill(0.25).join(","));
const lowered = [1, 2, 3];
lowered.fill(0.5);
lowered.push(4);
console.log(lowered);
const zeros = [1, 2];
zeros.fill(-0);
console.log(zeros);
const named = ["a", "b"];
named.fill("z");
console.log(named);
const flags = [true, false, true];
flags.fill(false);
console.log(flags);
const mixed = [1, "two", null];
mixed.fill(undefined);
console.log(mixed);
const point = { x: 1 };
const points = [null, null];
points.fill(point);
point.x = 2;
console.log(points, points[0] === points[1]);
const empty = [];
console.log(empty.fill(3), empty.length);
const alias = whole;
alias.fill(-1);
console.log(whole);
function filled(xs, v) {
  return xs.fill(v);
}
console.log(filled([4, 5], "x"), filled([], 1));
const counts = [0, 0, 0, 0];
console.log(counts.fill(2).join("+"));
