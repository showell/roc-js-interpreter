// Many empty functions, one a line (kava/compile_scaling.shale writes the
// `//@ repeat` block n times).
//
// **IT STRESSES** what every pass does once a function, with nothing else
// in the program to hide it: a function costs each pass only a few tokens,
// so a pass that copies or searches something the size of the program at
// each function (a table of every function, the type rules' tables, the
// ownership rules' gathered lists) shows at sizes the tier affords. The
// `calls` kernel's functions each cost a pass far more, which hid such a
// copy until n was in the hundreds (QUADRATIC.md, entry 11).
//
// Its plant is that entry's old code (kava before 4153c48), which this
// kernel sees grow faster than the code after it.
//
//@ n 50
//@ bound 2.15
//@ repeat
function f_K() {}
//@ end
console.log(1);
