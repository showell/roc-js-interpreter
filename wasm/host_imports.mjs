// The imports wasm/bench.mjs gives a WebAssembly module, by our own
// JavaScript.
//
// `wasi_kept(write, memory)` is bench.mjs's WASI: js-to-wasm's modules print
// through `wasi_snapshot_preview1.fd_write` alone (wasm/roc/Printing.roc),
// and the bench keeps what a run prints rather than writing it, as it keeps
// the JavaScript's console.log lines, so neither side's timing holds a
// write to a file. It takes file 1 alone and answers each call as node's
// WASI does: every byte written, errno 0.
//
// `write(text)` takes what the module prints, a string or bytes. `memory()`
// gives the instance's memory, which exists only once the module is
// instantiated.

const BAD_FILE = 8;

export function wasi_kept(write, memory) {
  return {
    wasi_snapshot_preview1: {
      fd_write(fd, iovs, count, written_at) {
        if (fd !== 1) return BAD_FILE;
        const view = new DataView(memory().buffer);
        let total = 0;
        for (let i = 0; i < count; i++) {
          const ptr = view.getUint32(iovs + 8 * i, true);
          const len = view.getUint32(iovs + 8 * i + 4, true);
          write(new Uint8Array(memory().buffer, ptr, len).slice());
          total += len;
        }
        view.setUint32(written_at, total, true);
        return 0;
      },
    },
  };
}
