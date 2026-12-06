// refused: unsupported: `new` of the builtin `Array` (line 3)
// node makes an array of 4 holes; a `try` must not catch a TypeError.
try { console.log(new Array(4).length); } catch (e) { console.log("caught", e.message); }
