// refused: unsupported: calling the builtin `Number` (line 3)
// node calls it (3); a `try` must not catch a TypeError node never throws.
try { console.log(Number("3")); } catch (e) { console.log("caught", e.message); }
