// The host a WebAssembly module of wasm/ runs under, in node. It reads the
// module's file, instantiates it with the imports of wasm/host_imports.mjs,
// whose printing goes to stdout as it comes, and calls its exported `main`.
//
//   node wasm/host.mjs <file.wasm>
//
// A module imports any of the imports; one that imports none prints
// nothing. A module that fails to load, lacks an export or traps ends node
// with an error, so the exit code is 0 only when `main` returned. A counted
// module's total goes to stderr after (below).
import { readFileSync, writeSync } from "node:fs";
import { host_imports } from "./host_imports.mjs";

const path = process.argv[2];
if (path === undefined) {
  process.stderr.write("usage: node wasm/host.mjs <file.wasm>\n");
  process.exit(2);
}

let memory = null;
const imports = host_imports(
  (text) => writeSync(1, text),
  () => memory,
);

const { instance } = await WebAssembly.instantiate(readFileSync(path), imports);
memory = instance.exports.memory;
instance.exports.main();
// A counted module (js-to-wasm's `counted` mode, wasm/roc/Counter.roc)
// exports `counted`, the instructions its blocks ran, an i64 global: its
// value is a BigInt, written whole to stderr once `main` returns, so that
// stdout stays the program's own.
if (instance.exports.counted instanceof WebAssembly.Global) {
  writeSync(2, `counted: ${instance.exports.counted.value}\n`);
}
