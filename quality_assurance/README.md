# quality_assurance/: every gate's entry point

Every gate of this repository starts here: one script per tier, each run
with no arguments from the repository's root, each printing a line a check,
PASS or FAIL with its numbers, and ending with `<script>: N of N passed`. A
change is done when the default gates pass (CLAUDE.md).

## The gates

| script | when | about how long |
|---|---|---|
| `shale quality_assurance/run_default_gates.shale` | every change, and at every merge | 24 minutes; it takes the heavy lock |
| `shale quality_assurance/run_canvas_demo_gates.shale` | after every merge, beside the default gates on the merged tree | two minutes of CPU, seven of wall on a busy box |
| `shale quality_assurance/run_js_vm_allocation_gates.shale` | a change to js-vm's allocations | two minutes; seconds when both builds are cached |
| `shale quality_assurance/run_compile_scaling_gates.shale` | before any merge that touches kava/ | past 11 minutes under load |
| `shale quality_assurance/run_playground_programs_on_x86_gates.shale` | a change to js-x86 or to the playground's programs | half a minute |

Each script's header lists what it runs. `gate_lines.shale` is their shared
library: a check's line, a script's run and the summary.

The playground's build (`js/build.shale`) and the book's
(`js-book/book.shale`) are gates of their own, outside this folder: each
writes into the box's dev channel.

## Where the rest lives

- **The program suites** stay beside the code and the libraries they use,
  and the entry points run them by path: js/ (`oracle`, `canvas`, `dump`,
  `controls`), wasm/ (`programs`, `counted`, `pages`), x86/ (`hello`, `fib`,
  `programs`, `kernels`, `kava`, `cost`), kava/ (`programs`) and each canvas
  demo's checks (canvas/*/, named in its README).
- **The test programs and goldens** stay beside the code they test:
  js/tests/, js/controls/, js/dump/, wasm/tests/, x86/tests/, x86/kernels/,
  kava/tests/, playground_canvas_goldens/ and the canvas demos' folders.
- **The Roc coding standard** is roc-apps': its `CLAUDE.md`,
  `docs/roc-style.md` and `docs/roc-notes.md`.
- **The benchmarks** are not gates. The races' scripts are in x86/ for now,
  and RACES.md says where each race stands against Roc. QUADRATIC.md is the
  ledger of the compiler's own slowdowns that the static checks hold.
