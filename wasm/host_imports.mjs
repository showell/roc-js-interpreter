// The imports wasm/bench.mjs gives a WebAssembly module, by our own
// JavaScript.
//
// `wasi_kept(write, memory)` is bench.mjs's WASI. js-to-wasm's modules
// import `wasi_snapshot_preview1.fd_write` and `proc_exit` alone
// (wasm/roc/Printing.roc), and a module must be given both to instantiate.
// The bench keeps what a run prints to file 1 rather than writing it, as it
// keeps the JavaScript's console.log lines, so its timing holds no write to
// a file. File 2 is a trap's message (Printing.roc's trap routine), written
// to stderr as it comes. Each `fd_write` is answered as node's WASI does:
// every byte written, errno 0. `proc_exit` is a trap's exit, the only call
// a module makes to it: it throws, unwinding the module, so the bench ends
// with an uncaught error and a non-zero exit, as a trap ends node's WASI.
//
// `write(text)` takes what the module prints, a string or bytes. `memory()`
// gives the instance's memory, which exists only once the module is
// instantiated.

import { writeSync } from "node:fs";

const BAD_FILE = 8;

export function wasi_kept(write, memory) {
  return {
    wasi_snapshot_preview1: {
      fd_write(fd, iovs, count, written_at) {
        if (fd !== 1 && fd !== 2) return BAD_FILE;
        const view = new DataView(memory().buffer);
        let total = 0;
        for (let i = 0; i < count; i++) {
          const ptr = view.getUint32(iovs + 8 * i, true);
          const len = view.getUint32(iovs + 8 * i + 4, true);
          const bytes = new Uint8Array(memory().buffer, ptr, len).slice();
          if (fd === 1) write(bytes);
          else writeSync(2, bytes);
          total += len;
        }
        view.setUint32(written_at, total, true);
        return 0;
      },
      proc_exit(code) {
        throw new Error(`the module trapped: proc_exit(${code})`);
      },
    },
  };
}
