// stops: x86: `split` to a limit is not compiled yet
// A split to a limit, whose second argument the routine doesn't take. Kava
// refuses it on a string it knows (`split` takes exactly one argument); one
// of a parameter, whose kind no rule proves, isn't judged, and reaches
// x86's own stop.
function parts(s) {
  return s.split(",", 2);
}
console.log("before");
console.log(parts("a,b,c"));
