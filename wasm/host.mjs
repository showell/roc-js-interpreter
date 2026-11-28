// The host a WebAssembly module of wasm/ runs under, in node. It reads the
// module's file, instantiates it with the imports below, and calls its
// exported `main`.
//
//   node wasm/host.mjs <file.wasm>
//
// The imports are `env.print(ptr, len)`: the `len` bytes at `ptr` in the
// module's exported `memory`, written to stdout as they are;
// `env.print_number(x)`: an f64 as console.log writes a number, and a
// newline; `env.write_number(x)`: the same with a space after it in place
// of the newline, for each but the last of console.log's numbers; and
// `env.remainder(a, b)`: JavaScript's own `a % b`, for the pairs the
// module's inline remainder doesn't take (wasm/roc/Lower.roc). A module
// imports any of them; one that imports none prints nothing. A module that
// fails to load, lacks an export or traps ends node with an error, so the
// exit code is 0 only when `main` returned. A counted module's total goes to
// stderr after (below).
import { readFileSync, writeSync } from "node:fs";

const path = process.argv[2];
if (path === undefined) {
  process.stderr.write("usage: node wasm/host.mjs <file.wasm>\n");
  process.exit(2);
}

// A number as console.log writes it: `String`'s spelling, but for -0,
// which console.log writes as `-0` and `String` as `0`.
function spelled(x) {
  return Object.is(x, -0) ? "-0" : String(x);
}

let memory = null;
const imports = {
  env: {
    print(ptr, len) {
      writeSync(1, new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0));
    },
    // A number as console.log spells it, then a newline.
    print_number(x) {
      writeSync(1, `${spelled(x)}\n`);
    },
    write_number(x) {
      writeSync(1, `${spelled(x)} `);
    },
    remainder(a, b) {
      return a % b;
    },
  },
};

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
