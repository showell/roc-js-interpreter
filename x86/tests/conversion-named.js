// A function of the program named as one of kava's conversions is no
// conversion: LoopInvariants plans a loop around a call of `divTrunc` only
// when the callee is the name declared nowhere (`is_conversion_call`). Here
// `divTrunc` pushes onto the array its walk walks, so a plan keeping the
// array's length and items' address would read stale items; the walk sees
// every pushed item, as in node. (A name declared nowhere is refused by
// js-x86 in plain JavaScript, so a conversion's name reaches a plan only from
// kava.)
function divTrunc(a, b) {
  if (a.length < 12) a.push(a.length * b);
  return a.length;
}

function grown(items) {
  let total = 0;
  for (const item of items) total = total + item + divTrunc(items, 3);
  return total;
}

console.log(grown([1, 2, 3]), grown([]));
