// The imports a WebAssembly module of wasm/ is given, the one home of them
// for wasm/host.mjs and wasm/bench.mjs: `env.print(ptr, len)`, the `len`
// bytes at `ptr` in the module's exported `memory`; `env.print_number(x)`,
// an f64 as console.log writes a number, and a newline;
// `env.write_number(x)`, the same with a space after it in place of the
// newline, for each but the last of console.log's numbers; and
// `env.remainder(a, b)`, JavaScript's own `a % b`, for the pairs the
// module's inline remainder doesn't take (wasm/roc/Lower.roc).
//
// `write(text)` takes what the module prints, a string, or bytes for
// `print`. `memory()` gives the instance's memory, which exists only once
// the module is instantiated.

// A number as console.log writes it: `String`'s spelling, but for -0,
// which console.log writes as `-0` and `String` as `0`.
export function spelled(x) {
  return Object.is(x, -0) ? "-0" : String(x);
}

export function host_imports(write, memory) {
  return {
    env: {
      print(ptr, len) {
        write(new Uint8Array(memory().buffer, ptr >>> 0, len >>> 0));
      },
      print_number(x) {
        write(`${spelled(x)}\n`);
      },
      write_number(x) {
        write(`${spelled(x)} `);
      },
      remainder(a, b) {
        return a % b;
      },
    },
  };
}
