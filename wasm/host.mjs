// The host a WebAssembly module of wasm/ runs under, in node. It reads the
// module's file and instantiates it with two sets of imports: node's own
// WASI (`node:wasi`, preview 1), which js-to-wasm's modules import alone
// (`fd_write`, wasm/roc/Printing.roc), and wasm/host_imports.mjs's `env`
// imports, which the first bricks' modules (wasm/roc/Hello.roc,
// FibonacciRemainder.roc) still print through.
//
//   node wasm/host.mjs <file.wasm>
//
// A module that exports `_start`, a WASI command, is started by node's WASI,
// which calls it; any other has its `main` called. A module that fails to
// load, lacks an export or traps ends node with an error, so the exit code
// is 0 only when the program returned. A counted module's total goes to
// stderr after (below). wasmtime runs the same js-to-wasm modules with
// nothing of ours (wasm/programs.shale runs both).
import { readFileSync, writeSync } from "node:fs";
import { host_imports } from "./host_imports.mjs";

const path = process.argv[2];
if (path === undefined) {
  process.stderr.write("usage: node wasm/host.mjs <file.wasm>\n");
  process.exit(2);
}

// node:wasi is marked experimental, and says so on stderr when it is first
// made; that line is no output of the program's, so it is left unsaid.
process.removeAllListeners("warning");
const { WASI } = await import("node:wasi");
const wasi = new WASI({ version: "preview1", returnOnExit: true });

let memory = null;
const imports = {
  ...host_imports(
    (text) => writeSync(1, text),
    () => memory,
  ),
  ...wasi.getImportObject(),
};

const { instance } = await WebAssembly.instantiate(readFileSync(path), imports);
memory = instance.exports.memory;
if (typeof instance.exports._start === "function") {
  const code = wasi.start(instance);
  if (code !== undefined && code !== 0) process.exit(code);
} else {
  instance.exports.main();
}
// A counted module (js-to-wasm's `counted` mode, wasm/roc/Counter.roc)
// exports `counted`, the instructions its blocks ran, an i64 global: its
// value is a BigInt, written whole to stderr once the program returns, so
// that stdout stays the program's own.
if (instance.exports.counted instanceof WebAssembly.Global) {
  writeSync(2, `counted: ${instance.exports.counted.value}\n`);
}
