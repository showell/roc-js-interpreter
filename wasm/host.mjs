// The host a WebAssembly module of wasm/ runs under, in node. It reads the
// module's file, instantiates it with the imports below, and calls its
// exported `main`.
//
//   node wasm/host.mjs <file.wasm>
//
// The imports are `env.print(ptr, len)`: the `len` bytes at `ptr` in the
// module's exported `memory`, written to stdout as they are; and
// `env.print_number(x)`: an f64 and a newline. A module imports either or
// both; one that imports neither prints nothing. A module that
// fails to load, lacks an export or traps ends node with an error, so the
// exit code is 0 only when `main` returned.
import { readFileSync, writeSync } from "node:fs";

const path = process.argv[2];
if (path === undefined) {
  process.stderr.write("usage: node wasm/host.mjs <file.wasm>\n");
  process.exit(2);
}

let memory = null;
const imports = {
  env: {
    print(ptr, len) {
      writeSync(1, new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0));
    },
    // A number as JavaScript spells it (`String`, as console.log does a
    // number), then a newline.
    print_number(x) {
      writeSync(1, `${x}\n`);
    },
  },
};

const { instance } = await WebAssembly.instantiate(readFileSync(path), imports);
memory = instance.exports.memory;
instance.exports.main();
