// refused: unsupported: `for ... in` (use `for ... of` over Object.keys) (line 3, column 6)
class P {}
for (const k in new P()) {
  console.log(k);
}
