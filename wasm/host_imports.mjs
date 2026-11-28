// The imports a WebAssembly module of wasm/ is given, the one home of them
// for wasm/host.mjs and wasm/bench.mjs: `env.print(ptr, len)`, the `len`
// bytes at `ptr` in the module's exported `memory`; `env.print_number(x)`,
// an f64 as console.log writes a number, and a newline;
// `env.write_number(x)`, the same with a space after it in place of the
// newline, for each but the last of console.log's numbers; and
// `env.remainder(a, b)`, JavaScript's own `a % b`, for the pairs the
// module's inline remainder doesn't take (wasm/roc/Lower.roc). For strings
// (wasm/roc/Strings.roc): `env.print_text(ptr, len)` and
// `env.write_text(ptr, len)`, a string's UTF-8 bytes and a newline or a
// space, console.log's last value and each before it; and
// `env.number_text(x, at)`, `String(x)`'s UTF-8 written into memory at `at`,
// its count of bytes the answer, for a string's `+` of a number (node
// spells the number, Steve's decision while wasm is young).
//
// `write(text)` takes what the module prints, a string, or bytes for
// `print`. `memory()` gives the instance's memory, which exists only once
// the module is instantiated.

// A number as console.log writes it: `String`'s spelling, but for -0,
// which console.log writes as `-0` and `String` as `0`.
export function spelled(x) {
  return Object.is(x, -0) ? "-0" : String(x);
}

// The most bytes a number's text takes, which the module leaves room for.
const NUMBER_TEXT_ROOM = 32;
const encoder = new TextEncoder();

export function host_imports(write, memory) {
  const bytes = (ptr, len) => new Uint8Array(memory().buffer, ptr >>> 0, len >>> 0);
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
      print_text(ptr, len) {
        write(bytes(ptr, len));
        write("\n");
      },
      write_text(ptr, len) {
        write(bytes(ptr, len));
        write(" ");
      },
      number_text(x, at) {
        const made = encoder.encode(String(x));
        if (made.length > NUMBER_TEXT_ROOM) throw new Error(`number_text: ${made.length} bytes`);
        bytes(at, made.length).set(made);
        return made.length;
      },
    },
  };
}
