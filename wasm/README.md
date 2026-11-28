# wasm/: a WebAssembly target, its first brick

This folder holds the start of a WebAssembly target for the JavaScript
subset: a writer of the WebAssembly binary format in Roc, a module it
writes that prints "hello, world", a numeric module it writes that computes
Fibonacci numbers modulo m in doubles, the structuring of bytecode jumps,
a first compiler of the subset's programs of numbers, js-to-wasm, and the
node host that runs the modules.

The code here was written by AI coding agents (Claude), with human
supervision.

## What is here

- **[roc/Wasm.roc](roc/Wasm.roc)** writes a module from plain Roc data, a
  `Wasm.Module`: the magic and version, then the type, import, function,
  table, memory, global, export, element, code and data sections in the
  order the format fixes, each left out when it is empty, with every count,
  index and integer immediate in LEB128, signed or unsigned. Its
  instructions are those numeric code needs: `i32`, `i64` and `f64`
  constants, arithmetic, bitwise operations and comparisons, the
  conversions and reinterprets between them (the trapping truncations and
  the saturating `trunc_sat` ones), loads and stores with alignment and
  offset, locals and globals, `block`, `loop`, `if`, `else`, `br`, `br_if`
  and `br_table` with block types, `select`, `unreachable`, `call` and
  `call_indirect`. The `end` that closes a function body, a global's
  initial value or a segment's offset is the writer's, so no expression can
  lack it; the `end` of a `block`, `loop` or `if` is the caller's `End`.
  The imports are functions, a data segment is active in memory 0, and an
  element segment in table 0.
- **[roc/Hello.roc](roc/Hello.roc)** is an app on Roc's default platform.
  Given a text, it prints as hex the module that imports
  `env.print(ptr, len)`, holds the text in a data segment at the start of
  its memory, and exports that memory as `memory` and a function `main`
  that hands the host the text's place and length.
- **[roc/FibonacciRemainder.roc](roc/FibonacciRemainder.roc)** is a second
  app. Given n and m, it prints as hex the module whose `main` steps
  a, b = b, (a + b) mod m n times in f64 locals, by a `loop` inside a
  `block` with an i64 count, and hands a to the host's
  `env.print_number(f64)`. f64 has no remainder, so the module computes
  x - trunc(x / m) * m, which is JavaScript's `%` exactly for m up to 2^52;
  [fibonacci_remainder.js](fibonacci_remainder.js) is the same loop in
  plain JavaScript.
- **[roc/Structure.roc](roc/Structure.roc)** turns a function's bytecode,
  whose jumps go by offsets, into WebAssembly's structured control: nested
  `block`, `loop` and `if`, and `br` and `br_if` by depth. It is Norman
  Ramsey's "Beyond Relooper" (ICFP 2022) dominator-tree method, with one
  change: a loop's exits are placed after its `loop`, not inside it. An
  irreducible graph is refused, naming the jump, and so is a `try`, whose
  handler no jump names. `Structure.structured_items` gives the skeleton
  only: each bytecode instruction that isn't a jump is a `Code` item by its
  place, and each conditional jump a `Taken` item, an `i32` that is nonzero
  when the jump is taken, before the `if` or `br_if` that reads it. **A
  `Skip*`-style jump** (`SkipIfFalsy`, `SkipIfTruthy`, `SkipIfDefined`,
  `SkipIfNotUndefined`) keeps its value on the stack on the taken arm and
  drops it on the other, which the skeleton doesn't mark, so a backend
  keeps that value in a local or drops it in the arm that falls through.
- **[roc/WasmStructure.roc](roc/WasmStructure.roc)** is the app
  `wasm-structure "<program>"`: it compiles a program with js/roc's front
  end and prints each code's skeleton, a line a code, as `Structure.text`
  spells it (`0-1 loop 2-4 t5 i32.eqz if 6-10 br 1 end end 12-17`). Its
  `roc test` runs Structure.roc's expects: straight code, `if` and `else`,
  `while`, `do ... while`, nested and labelled `break` and `continue`, a
  `&&`, an early `return` inside a loop, and the refusals.
- **[roc/Lower.roc](roc/Lower.roc)** lowers a program's bytecode to a
  module, for programs of numbers alone: every value an `f64` (locals,
  parameters, arguments, results), `+ - * / %`, the comparisons (booleans
  as `i32`s that only tests and `===` read), `if`, loops with `break` and
  `continue`, `&&` and `||`, calls between function declarations, `return`,
  and `console.log` of numbers. The bytecode's stack is wasm's own inside a
  run of instructions, and locals, one a depth and a kind, across each
  control, so a `Skip*` jump's kept value is where both arms expect it. `%`
  is i64's exact `rem_s` for integers up to 2^53 and the host's `%`
  otherwise. A pass over each function first finds the kinds at each place
  and the variables certainly assigned, so a read that may come before an
  assignment, a string, `null`, `undefined`, an object, an array, a
  closure, a `try` and the rest are refused at compile time, naming the
  construct, its code and its instruction.
- **[roc/JsToWasm.roc](roc/JsToWasm.roc)** is the app `js-to-wasm
  "<program>"`: the program's module as hex, as js-x86 prints its
  executable (Roc's default platform writes only stdout), or a line
  `js-to-wasm: refused: ...` and exit 1. Its `roc test` runs Lower.roc's
  expects with Structure.roc's and Wasm.roc's.
- **[roc/Counter.roc](roc/Counter.roc)** is js-to-wasm's counted mode,
  `js-to-wasm "<program>" counted`, wasm's rung 1: an exported `i64` global,
  `counted`, which each block adds its static instruction count to at its
  start, so the total is exactly the instructions the module ran, whatever
  the box's load. Its header says where a block starts.
- **[host.mjs](host.mjs)** is the host, in node: it instantiates a module
  with [host_imports.mjs](host_imports.mjs)'s imports, `env.print` (the
  bytes from the module's memory, written to stdout as they are),
  `env.print_number` (a number as console.log spells it, -0 as `-0`, and a
  newline), `env.write_number` (the same with a space in place of the
  newline, for each but the last of console.log's numbers) and
  `env.remainder` (JavaScript's own `%`), and calls `main`. A module that
  fails to load or traps ends node with an error. A counted module's total
  goes to stderr, `counted: N`, when `main` returns.
- **[bench.mjs](bench.mjs)** is the one-process bench for rungs 2 and 3: a
  module and its program's JavaScript run alternately in one node, the
  warm-up runs left out, the first run reported apart, and the medians of
  wall and CPU time; `node --no-liftoff` or `--liftoff-only` pins V8's wasm
  tier, and the report says which tier was asked for.
  [bench.shale](bench.shale) runs it, niced and under the box's heavy lock,
  on the programs long enough to time, among them the race candidate
  [race/fib_remainder_race.js](race/fib_remainder_race.js), F(n) mod 2^52 - 1
  at about a second of node's CPU. Timings are the orchestrator's to run.

## How it is checked

`shale wasm/hello.shale`, from the repository's root, runs
`roc test wasm/roc/Hello.roc`, which runs every expect of Wasm.roc and
Hello.roc, and holds their number exactly. The expects hold LEB128 at the
edges of each byte count and at the 64-bit limits, each instruction's
bytes, small modules byte for byte, and the hello module whole, section by
section. Then it builds Hello.roc on the dev backend, writes the module for
"hello, world" and a newline under the build mount as `hello.wasm`, runs it
under node through host.mjs, and holds what it printed and its exit code
exactly.

`shale wasm/fibonacci_remainder.shale` runs FibonacciRemainder.roc's
expects (Wasm.roc's among them), holding their number exactly, then for
each of a few cases of n and m writes the module, runs it under node and
holds what it printed to what fibonacci_remainder.js prints under node,
exactly. The cases include m = 2^52 - 1, where an inexact remainder would
show.

`shale wasm/programs.shale` builds js-to-wasm, compiles each program in
[tests/](tests/) to a module, runs it under node through host.mjs and
holds what it printed to node running the program itself, exactly: a
recursive and an iterative fib, F(n) mod m in doubles at
fibonacci_remainder.js's moduli, nested and labelled loops with `break`
and `continue`, calls between functions, and printing's edges (-0, NaN,
the infinities, 1e21, 0.1 + 0.2, `%`'s signs). Each program in
[tests/refused/](tests/refused/) names in its first line, `// refused:
<text>`, the refusal it must come to (a string, an object, a closure).

`shale wasm/counted.shale` holds the counted mode to a loop whose count
is worked out by hand in its header: a loop of n trips runs 17 + 15 n
instructions, at n = 0, 1, 10 and 1,000, the same on a second run, and the
uncounted module prints the program's lines alone.

`check.shale` runs all four, and runs `roc check` and `roc test` of Hello.roc,
FibonacciRemainder.roc and JsToWasm.roc as roots. wasm/lints.shale gives the Roc lints
the specification's short words (wasm/accepted_terms.txt: `eqz`, `tee`,
`rotl`), which they would otherwise read as abbreviations.

## The reference

The binary format is the WebAssembly core specification's, chapter 5,
"Binary Format" (<https://webassembly.github.io/spec/core/binary/>): its
section ids and order, the value types' bytes, the opcodes, and LEB128 as
it defines it. A byte here that differs from the specification is a bug in
the writer.
