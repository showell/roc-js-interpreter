# wasm/: a WebAssembly target, its first brick

This folder holds the start of a WebAssembly target for the JavaScript
subset: a writer of the WebAssembly binary format in Roc, a module it
writes that prints "hello, world", and the node host that runs it. Nothing
here compiles JavaScript yet; it is to WebAssembly what x86/hello.shale is to
x86-64.

The code here was written by AI coding agents (Claude), with human
supervision.

## What is here

- **[roc/Leb128.roc](roc/Leb128.roc)** writes integers in LEB128, signed
  and unsigned, the encoding the format gives every count, index, size and
  integer immediate.
- **[roc/Wasm.roc](roc/Wasm.roc)** writes a module from plain Roc data, a
  `Wasm.Module`: the magic and version, then the type, import, function,
  memory, export, code and data sections in the order the format fixes,
  each left out when it is empty. Its instructions are the few a first
  module needs (`i32.const`, `i64.const`, `i32.add`, `call`, `local.get`,
  `local.set`, `drop`, `return`); the `end` that closes a function body or
  a data segment's offset is the writer's, so no expression can lack it.
  The imports are functions, and a data segment is active in memory 0.
- **[roc/Hello.roc](roc/Hello.roc)** is an app on Roc's default platform.
  Given a text, it prints as hex the module that imports
  `env.print(ptr, len)`, holds the text in a data segment at the start of
  its memory, and exports that memory as `memory` and a function `main`
  that hands the host the text's place and length.
- **[host.mjs](host.mjs)** is the host, in node: it instantiates a module,
  supplies `env.print` (the bytes from the module's memory, written to
  stdout as they are) and calls `main`. A module that fails to load or
  traps ends node with an error.

## How it is checked

`shale wasm/hello.shale`, from the repository's root, runs
`roc test wasm/roc/Hello.roc`, which runs every expect of the three
modules, and holds their number exactly. The expects hold LEB128 at the
edges of each byte count and at the 64-bit limits, each instruction's
bytes, small modules byte for byte, and the hello module whole, section by
section. Then it builds Hello.roc on the dev backend, writes the module for
"hello, world" and a newline under the build mount as `hello.wasm`, runs it
under node through host.mjs, and holds what it printed and its exit code
exactly. `check.shale` runs it, and runs `roc check` and `roc test` of
Hello.roc as a root.

## The reference

The binary format is the WebAssembly core specification's, chapter 5,
"Binary Format" (<https://webassembly.github.io/spec/core/binary/>): its
section ids and order, the value types' bytes, the opcodes, and LEB128 as
it defines it. A byte here that differs from the specification is a bug in
the writer.
