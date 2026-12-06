// A cycle console.log numbers (`<ref *1>`) is garbage once the program
// drops it. x86/programs.shale holds this program's heapstat line (HEAP_HELD), so an
// executable that keeps a printed argument's values alive past the print
// shows in what is live at its exit.
function printed() {
  const o = { data: { inner: { deep: [] } } };
  for (let i = 0; i < 2000; i++) o.data.inner.deep.push(i * 1.5);
  o.self = o;
  console.log(o);
}
printed();
console.log("done");
