// The host a WebAssembly module of wasm/ runs under, in node. It reads the
// module's file and instantiates it with two sets of imports: node's own
// WASI (`node:wasi`, preview 1), which js-to-wasm's modules import alone
// (`fd_write`, wasm/roc/Printing.roc), and wasm/host_imports.mjs's `env`
// imports, which the first bricks' modules (wasm/roc/Hello.roc,
// FibonacciRemainder.roc) still print through.
//
//   node wasm/host.mjs <file.wasm> [argument ...]
//
// The module's WASI arguments are the file's path and the arguments after
// it: js-to-wasm's modules read none, and Roc's squares race
// (x86/squares/race_wasm.roc) reads its four numbers there.
//
// A module that exports `_start`, a WASI command, is started by node's WASI,
// which calls it; any other has its `main` called. A module that fails to
// load, lacks an export or traps ends node with an error, so the exit code
// is 0 only when the program returned. A counted module's total goes to
// stderr after (below). wasmtime runs the same js-to-wasm modules with
// nothing of ours (wasm/programs.shale runs both).
import { readFileSync, writeSync } from "node:fs";
import { setFlagsFromString } from "node:v8";
import { host_imports } from "./host_imports.mjs";

// node:wasi's syscalls are V8 fast API calls, which wasm code makes with no
// trip through JavaScript, and node 22's fast `fd_write` can read the
// memory at a place gone stale once the memory has grown past about 32 MiB
// (512 pages in one memory.grow, or about 3,000 one at a time): node dies
// of SIGSEGV after the write's first bytes, now and then. The allocator
// (wasm/roc/Strings.roc) grows the memory by doubling, so a program of
// 40 MB met it most runs. Turned off, each syscall is V8's ordinary call,
// which reads the memory afresh; wasmtime, and wasm/bench.mjs, whose
// `fd_write` is JavaScript's, never had it.
setFlagsFromString("--no-turbo-fast-api-calls");

const path = process.argv[2];
if (path === undefined) {
  process.stderr.write("usage: node wasm/host.mjs <file.wasm>\n");
  process.exit(2);
}

// node:wasi is marked experimental, and says so on stderr when it is first
// made; that line is no output of the program's, so it is left unsaid.
process.removeAllListeners("warning");
const { WASI } = await import("node:wasi");
const wasi = new WASI({ version: "preview1", args: process.argv.slice(2), returnOnExit: true });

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
// With WASM_PAGES=1 in its environment, the memory's pages once the program
// returns, to stderr: memory.size, which wasm/pages.shale holds.
if (process.env.WASM_PAGES === "1") {
  writeSync(2, `pages: ${memory.buffer.byteLength / 65536}\n`);
}
