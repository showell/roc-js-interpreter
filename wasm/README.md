# wasm/: a WebAssembly target, its first brick

This folder holds the start of a WebAssembly target for the JavaScript
subset: a writer of the WebAssembly binary format in Roc, a module it
writes that prints "hello, world", a numeric module it writes that computes
Fibonacci numbers modulo m in doubles, and the node host that runs them. Nothing
here compiles JavaScript yet; it is to WebAssembly what x86/hello.shale is to
x86-64.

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
- **[host.mjs](host.mjs)** is the host, in node: it instantiates a module,
  supplies `env.print` (the bytes from the module's memory, written to
  stdout as they are) and `env.print_number` (a number as JavaScript spells
  it, and a newline), and calls `main`. A module that fails to load or
  traps ends node with an error.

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

`check.shale` runs both, and runs `roc check` and `roc test` of Hello.roc
and FibonacciRemainder.roc as roots. wasm/lints.shale gives the Roc lints
the specification's short words (wasm/accepted_terms.txt: `eqz`, `tee`,
`rotl`), which they would otherwise read as abbreviations.

## The reference

The binary format is the WebAssembly core specification's, chapter 5,
"Binary Format" (<https://webassembly.github.io/spec/core/binary/>): its
section ids and order, the value types' bytes, the opcodes, and LEB128 as
it defines it. A byte here that differs from the specification is a bug in
the writer.
